// An Emby server as a Provider, for its signed-in user. Rows reuse Plex's hub
// ids where they mean the same thing, so they share their titles.

import 'dart:convert';

import 'package:oriel_media/oriel_media.dart';

import 'api.dart' as api;
import 'client.dart';
import 'convert.dart' as convert;
import 'playback.dart';

typedef Text = String Function(String key, [Map<String, Object> vars]);

const _kinds = {'movies': LibraryKind.movie, 'tvshows': LibraryKind.show};

const _sorts = {
  Sort.title: {'SortBy': 'SortName', 'SortOrder': 'Ascending'},
  Sort.added: {'SortBy': 'DateCreated,SortName', 'SortOrder': 'Descending'},
  Sort.released: {'SortBy': 'PremiereDate,ProductionYear,SortName', 'SortOrder': 'Descending'},
  Sort.rating: {'SortBy': 'CommunityRating,SortName', 'SortOrder': 'Descending'},
  Sort.watched: {'SortBy': 'DatePlayed,SortName', 'SortOrder': 'Descending'},
  Sort.duration: {'SortBy': 'Runtime,SortName', 'SortOrder': 'Descending'},
};

/// Emby tells HD from SD by the picture's size, so resolution has three values.
const _resolutions = [Choice('4k', '4K'), Choice('hd', 'HD'), Choice('sd', 'SD')];

/// A decade's years, which Emby filters by: '1990' is 1990–1999.
String _decade(String start) => [for (var i = 0; i < 10; i++) int.parse(start) + i].join(',');

Params _paging(PageRange? page) => page == null ? {} : {'StartIndex': page.start, 'Limit': page.size};

Paged<Item> _paged(Json r, [String? library]) {
  final items = jsonList(r['Items']);
  return Paged(jsonInt(r['TotalRecordCount']) ?? items.length, [for (final i in items) convert.item(i, library)]);
}

class EmbyProvider implements Provider {
  EmbyProvider(this._server, this._t, {TrackChoices? choices}) : choices = choices ?? TrackChoices();

  final Server _server;
  final Text _t;
  final TrackChoices choices;

  @override
  late final EmbyPlayback playback = EmbyPlayback(_server, choices: choices);

  // Emby has no Watchlist.
  @override
  Watchlist? get watchlist => null;

  @override
  ServerInfo get server => ServerInfo(id: _server.id, name: _server.name, local: _server.local, address: _server.address);

  @override
  MediaSource mediaSource() => MediaSource(_server.address, {'Authorization': _server.client.authorization(_server.token)});

  // Emby keeps the tracks a title last played with, but a choice made before
  // playing stays on this box.
  @override
  Features get features => const Features(hdrFilter: true, savedTracks: false, collections: true);

  Future<Json> _list(String path, [Params params = const {}]) async => ((await api.get(_server, path, {'Fields': api.list, ...params})) as Map).cast();
  Future<Json> _details(String id) async => ((await api.get(_server, '${_server.user}/Items/$id')) as Map).cast();

  Future<List<Item>> _items(String path, [Params params = const {}, String? library]) async =>
      [for (final i in jsonList((await _list(path, params))['Items'])) if (!convert.missing(i)) convert.item(i, library)];

  String get _all => '${_server.user}/Items';

  @override
  Future<List<Library>> libraries() async {
    final r = (await api.get(_server, '${_server.user}/Views')) as Map;
    return [
      for (final v in jsonList(r['Items']))
        if (_kinds[v['CollectionType']] case final kind?) Library(id: '${v['Id']}', title: v['Name'] as String? ?? '', kind: kind),
    ];
  }

  Future<LibraryKind?> _kindOf(String library) async => library.isEmpty ? null : (await libraries()).where((l) => l.id == library).firstOrNull?.kind;

  Future<List<Item>> _latest(String library) async =>
      [for (final i in jsonList(await api.get(_server, '$_all/Latest', {'ParentId': library, 'Limit': 24, 'Fields': api.list}))) convert.item(i, library)];

  /// Started titles; newer servers add each started show's next episode.
  Future<List<Item>> _resume([String? library]) => _items('$_all/Resume', {'ParentId': library, 'Limit': 24, 'MediaTypes': 'Video'}, library);

  /// The next episode of each started show. Servers that list these with the
  /// started titles give none here unless asked to.
  Future<List<Item>> _nextUp([String? library]) => _items('/Shows/NextUp', {'ParentId': library, 'Limit': 24, 'LegacyNextUp': true}, library);

  /// Continue Watching, then the next episodes it doesn't hold.
  Future<(List<Item>, List<Item>)> _started([String? library]) async {
    final (resume, next) = await (_resume(library), _nextUp(library)).wait;
    final ids = {for (final i in resume) i.id};
    return (resume, next.where((i) => !ids.contains(i.id)).toList());
  }

  /// What a library listing asks for; no library means the whole server, as
  /// a person's titles do.
  Future<Params> _query(String library, TitleQuery q) async {
    final kind = await _kindOf(library);
    final f = q.filters;
    final resolution = f[FilterField.resolution];
    return {
      'ParentId': q.collection ?? (library.isEmpty ? null : library),
      'Recursive': true,
      'IncludeItemTypes': switch (kind) { LibraryKind.show => 'Series', LibraryKind.movie => 'Movie', null => 'Movie,Series' },
      ..._sorts[q.sort]!,
      'Filters': q.unwatched ? 'IsUnplayed' : null,
      'Genres': f[FilterField.genre],
      'Years': f[FilterField.year] == null ? null : _decade(f[FilterField.year]!),
      'OfficialRatings': f[FilterField.contentRating],
      'ExtendedVideoTypes': f[FilterField.hdr] == null ? null : 'Hdr10,Hdr10Plus,HyperLogGamma,DolbyVision',
      // Emby counts 4K as HD too.
      'Is4K': switch (resolution) { '4k' => true, 'hd' => false, _ => null },
      'IsHD': switch (resolution) { 'hd' => true, 'sd' => false, _ => null },
      'PersonIds': q.person,
    };
  }

  @override
  void invalidate() => _server.cache.clear();

  @override
  Future<List<MediaRow>> home() async {
    final libraries = await this.libraries();
    final latest = [for (final l in libraries) _latest(l.id).then((items) => rowOf('latest.${l.id}', _t('rows.latestIn', {'library': l.title}), items))].wait;
    final ((resume, next), added) = await (_started(), latest).wait;
    return [
      rowOf('home.continue', _t('hub.home.continue'), resume),
      rowOf('home.ondeck', _t('hub.home.ondeck'), next),
      ...added,
    ].where((r) => r.items.isNotEmpty).toList();
  }

  @override
  Future<List<MediaRow>> libraryRows(String library) async {
    final shows = await _kindOf(library) == LibraryKind.show;
    final rows = await [
      shows
          ? _started(library).then((s) => rowOf('home.ondeck', _t('hub.home.ondeck'), [...s.$1, ...s.$2]))
          : _resume(library).then((items) => rowOf('inprogress', _t('hub.inprogress'), items)),
      _latest(library).then((items) => rowOf('recentlyadded', _t('hub.recentlyadded'), items)),
      _items(_all, {
        'ParentId': library,
        'Recursive': true,
        'IncludeItemTypes': shows ? 'Series' : 'Movie',
        'Filters': 'IsUnplayed',
        'SortBy': 'CommunityRating',
        'SortOrder': 'Descending',
        'Limit': 24,
      }, library).then((items) => rowOf('topunwatched', _t('hub.topunwatched'), items)),
    ].wait;
    return rows.where((r) => r.items.isNotEmpty).toList();
  }

  @override
  Future<Paged<Item>> titles(String library, TitleQuery q, [PageRange? page]) async =>
      _paged(await _list(_all, {...await _query(library, q), ..._paging(page)}), library.isEmpty ? null : library);

  @override
  Future<List<Choice>> filterValues(String library, FilterField field) async {
    if (field == FilterField.resolution) return _resolutions;
    final q = await _query(library, const TitleQuery());
    Future<List<String>> names(String path) async => [
          for (final v in jsonList(((await api.get(_server, path, {
            'ParentId': q['ParentId'],
            'IncludeItemTypes': q['IncludeItemTypes'],
            'Recursive': true,
            'SortBy': 'SortName',
          })) as Map)['Items']))
            if (v['Name'] case final String name when name.isNotEmpty) name,
        ];
    switch (field) {
      case FilterField.genre:
        return [for (final g in await names('/Genres')) Choice(g, g)];
      case FilterField.contentRating:
        // Emby lists ratings as text, so "FSK-6" would follow "FSK-18".
        return [for (final r in await names('/OfficialRatings')) Choice(r, ageRatingLabel(parseAgeRating(r)))]..sort((a, b) => compareNatural(a.title, b.title));
      default:
        final decades = {for (final y in await names('/Years')) if (int.tryParse(y) case final year?) year ~/ 10 * 10}.toList()..sort((a, b) => b.compareTo(a));
        return [for (final d in decades) Choice('$d', '${d}s')];
    }
  }

  // Emby lists the first characters titles start with, '#' for digits and
  // signs, but not how many start with each, so each one is counted. Cached as
  // one entry so counting doesn't evict others from the shared reply cache.
  @override
  Future<List<({String key, int size})>> letters(String library, TitleQuery q) async {
    final base = {...await _query(library, q.copyWith(sort: Sort.title))}..removeWhere((_, v) => v == null);
    return api.cached(_server, '${_server.id}/${_server.userId}/letters?${jsonEncode(base)}', () async {
      final query = {'UserId': _server.userId, ...base};
      final keys = [for (final p in jsonList(await _server.get('/Items/Prefixes', query))) if (p['Name'] case final String key when key.isNotEmpty) key];
      final sizes = await [
        for (final key in keys) _server.get(_all, {...query, 'Limit': 0, if (key == '#') 'NameLessThan': 'A' else 'NameStartsWith': key}).then((r) => jsonInt((r as Map)['TotalRecordCount']) ?? 0),
      ].wait;
      return [for (final (i, key) in keys.indexed) if (sizes[i] > 0) (key: key, size: sizes[i])];
    });
  }

  @override
  Future<Paged<Item>> collections(String library, [PageRange? page]) async =>
      _paged(await _list(_all, {'ParentId': library, 'Recursive': true, 'IncludeItemTypes': 'BoxSet', 'SortBy': 'SortName', ..._paging(page)}), library);

  @override
  Future<Paged<Item>> collection(String id, [PageRange? page]) async => _paged(await _list(_all, {'ParentId': id, 'SortBy': 'PremiereDate,SortName', ..._paging(page)}));

  @override
  Future<Paged<Item>> playlists([PageRange? page]) async =>
      _paged(await _list(_all, {'IncludeItemTypes': 'Playlist', 'Recursive': true, 'SortBy': 'SortName', ..._paging(page)}));

  @override
  Future<Paged<Item>> playlist(String id, [PageRange? page]) async => _paged(await _list('/Playlists/$id/Items', _paging(page)));

  @override
  Future<Item?> item(String id) async {
    Json j;
    try {
      j = await _details(id);
    } on ServerError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
    final out = choices.apply(convert.item(j));
    if (out.kind != Kind.show) return out;
    try {
      final next = (await _items('/Shows/NextUp', {'SeriesId': id, 'Limit': 1})).firstOrNull;
      return next == null ? out : out.copyWith(next: next);
    } catch (_) {
      return out;
    }
  }

  @override
  Future<List<Item>> children(String id) async {
    final parent = await _details(id);
    if (parent['Type'] == 'Series') return _items('/Shows/$id/Seasons');
    if (parent['Type'] == 'Season' && parent['SeriesId'] != null) return _items('/Shows/${parent['SeriesId']}/Episodes', {'SeasonId': id});
    return _items(_all, {'ParentId': id});
  }

  @override
  Future<List<MediaRow>> related(String id) async {
    final items = await _items('/Items/$id/Similar', {'Limit': 24});
    return items.isEmpty ? [] : [rowOf('similar', _t('hub.similar'), items)];
  }

  @override
  Future<List<MediaRow>> search(String text) async {
    final items = await _items(_all, {'SearchTerm': text, 'Recursive': true, 'IncludeItemTypes': 'Movie,Series,Episode,BoxSet', 'Limit': 60});
    final groups = <Kind, List<Item>>{};
    for (final i in items) {
      (groups[i.kind] ??= []).add(i);
    }
    return [for (final e in groups.entries) rowOf('search.${e.key.name}', e.key.name, e.value)];
  }

  @override
  Future<void> setWatched(String id, bool watched) async {
    await _server.send(watched ? 'POST' : 'DELETE', '${_server.user}/PlayedItems/$id');
    _server.cache.clear();
  }

  @override
  ImageSource image(ArtRef ref, int w, int h, {bool blur = false, bool logo = false}) => api.imageSource(_server, ref, w, h, blur: blur, logo: logo);
}
