// A Jellyfin server as a Provider, for its signed-in user. Rows reuse Plex's
// hub ids where they mean the same thing, so they share their titles.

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

/// Jellyfin tells HD from SD by the picture's size, so resolution has three values.
const _resolutions = [Choice('4k', '4K'), Choice('hd', 'HD'), Choice('sd', 'SD')];

/// A decade's years, which Jellyfin filters by: '1990' is 1990–1999.
String _decade(String start) => [for (var i = 0; i < 10; i++) int.parse(start) + i].join(',');

final _letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split('');

/// Media segments that mean an intro or credits; Jellyfin's Outro is the credits.
const _segments = {'Intro': MarkerKind.intro, 'Outro': MarkerKind.credits};

/// A page of a listing. Jellyfin reads Limit=0 as no limit, so a count asks
/// for one item.
Params _paging(PageRange? page) => page == null ? {} : {'StartIndex': page.start, 'Limit': page.size < 1 ? 1 : page.size};

Paged<Item> _paged(Object? r, [PageRange? page, String? library]) {
  final items = jsonList((r as Map)['Items']);
  return Paged((r['TotalRecordCount'] as num?)?.toInt() ?? items.length, page?.size == 0 ? [] : [for (final i in items) convert.item(i, library)]);
}

class JellyfinProvider implements Provider {
  JellyfinProvider(this._server, this._t, {TrackChoices? choices}) : choices = choices ?? TrackChoices();

  final Server _server;
  final Text _t;
  final TrackChoices choices;

  @override
  late final JellyfinPlayback playback = JellyfinPlayback(_server, choices: choices);

  // Jellyfin has no Watchlist, and its box sets span the server, so it lists
  // no collections per library.
  @override
  Watchlist? get watchlist => null;

  @override
  Future<Paged<Item>> collections(String library, [PageRange? page]) async => const Paged(0, []);

  @override
  ServerInfo get server => ServerInfo(id: _server.id, name: _server.name, local: _server.local, address: _server.address);

  @override
  MediaSource mediaSource() => MediaSource(_server.address, {'Authorization': _server.client.authorization(_server.token)});

  // Jellyfin has no HDR filter, and track choices stay on this box.
  @override
  Features get features => const Features(hdrFilter: false, savedTracks: false, collections: false);

  Future<Json> _list(String path, [Params params = const {}]) async => ((await api.get(_server, path, {'Fields': api.list, ...params})) as Map).cast();
  Future<Json> _details(String id) async => ((await api.get(_server, '/Items/$id', {'Fields': api.detail})) as Map).cast();

  Future<List<Item>> _items(String path, [Params params = const {}, String? library]) async =>
      [for (final i in jsonList((await _list(path, params))['Items'])) convert.item(i, library)];

  @override
  Future<List<Library>> libraries() async {
    final r = (await api.get(_server, '/UserViews')) as Map;
    return [
      for (final v in jsonList(r['Items']))
        if (_kinds[v['CollectionType']] case final kind?) Library(id: v['Id'] as String, title: v['Name'] as String? ?? '', kind: kind),
    ];
  }

  Future<List<Item>> _latest(String library) async =>
      [for (final i in jsonList(await api.get(_server, '/Items/Latest', {'ParentId': library, 'Limit': 24, 'Fields': api.list}))) convert.item(i, library)];
  Future<List<Item>> _resume([String? library]) => _items('/UserItems/Resume', {'ParentId': library, 'Limit': 24, 'MediaTypes': 'Video'}, library);
  Future<List<Item>> _nextUp([String? library]) => _items('/Shows/NextUp', {'ParentId': library, 'Limit': 24, 'EnableResumable': false}, library);

  /// What a library listing asks for; no library means the whole server, as
  /// a person's titles do.
  Future<Params> _query(String library, TitleQuery q) async {
    final kind = library.isEmpty ? null : (await libraries()).where((l) => l.id == library).firstOrNull?.kind;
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
      'Is4K': resolution == '4k' ? true : null,
      'IsHD': resolution == 'hd' ? true : (resolution == 'sd' ? false : null),
      'PersonIds': q.person,
    };
  }

  /// Intro and credits from the server's media segments; none when it has none.
  Future<List<Marker>> _markers(String id, int duration) async {
    Object? r;
    try {
      r = await api.get(_server, '/MediaSegments/$id');
    } catch (_) {
      return [];
    }
    return [
      for (final s in jsonList((r as Map?)?['Items']))
        if (_segments[s['Type']] case final kind?)
          () {
            final start = ((s['StartTicks'] as num) / 10000).round(), end = ((s['EndTicks'] as num) / 10000).round();
            return Marker(kind, start, end, isFinal: kind == MarkerKind.credits && duration > 0 && end >= duration - 5000);
          }(),
    ];
  }

  Future<int> _count(Params params) async {
    final query = {'userId': _server.userId, ...params, 'Limit': 1}..removeWhere((_, v) => v == null);
    return ((await _server.get('/Items', query) as Map)['TotalRecordCount'] as num?)?.toInt() ?? 0;
  }

  @override
  void invalidate() => _server.cache.clear();

  @override
  Future<List<MediaRow>> home() async {
    final libraries = await this.libraries();
    final rows = await [
      _resume().then((items) => rowOf('home.continue', _t('hub.home.continue'), items)),
      _nextUp().then((items) => rowOf('home.ondeck', _t('hub.home.ondeck'), items)),
      for (final l in libraries) _latest(l.id).then((items) => rowOf('latest.${l.id}', _t('rows.latestIn', {'library': l.title}), items)),
    ].wait;
    return rows.where((r) => r.items.isNotEmpty).toList();
  }

  @override
  Future<List<MediaRow>> libraryRows(String library) async {
    final shows = (await libraries()).where((l) => l.id == library).firstOrNull?.kind == LibraryKind.show;
    final rows = await [
      shows
          ? _nextUp(library).then((items) => rowOf('home.ondeck', _t('hub.home.ondeck'), items))
          : _resume(library).then((items) => rowOf('inprogress', _t('hub.inprogress'), items)),
      _latest(library).then((items) => rowOf('recentlyadded', _t('hub.recentlyadded'), items)),
      _items('/Items', {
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
      _paged(await _list('/Items', {...await _query(library, q), ..._paging(page)}), page, library.isEmpty ? null : library);

  @override
  Future<List<Choice>> filterValues(String library, FilterField field) async {
    if (field == FilterField.resolution) return _resolutions;
    final q = await _query(library, const TitleQuery());
    final v = (await api.get(_server, '/Items/Filters', {'ParentId': q['ParentId'], 'IncludeItemTypes': q['IncludeItemTypes']})) as Map;
    switch (field) {
      case FilterField.genre:
        return [for (final g in (v['Genres'] as List? ?? const [])) Choice('$g', '$g')];
      case FilterField.contentRating:
        // Jellyfin sorts ratings as text, so "FSK-6" would follow "FSK-18".
        return [for (final r in (v['OfficialRatings'] as List? ?? const [])) Choice('$r', ageRatingLabel(parseAgeRating('$r')))]
          ..sort((a, b) => compareNatural(a.title, b.title));
      default:
        final decades = {for (final y in (v['Years'] as List? ?? const [])) '${(y as num).toInt() ~/ 10 * 10}'}.toList()..sort((a, b) => b.compareTo(a));
        return [for (final d in decades) Choice(d, '${d}s')];
    }
  }

  // Jellyfin has no count per first letter, so each one is counted: titles
  // sorting before A, then each letter. Cached as one entry so counting
  // letters doesn't evict 27 slots from the shared reply cache.
  @override
  Future<List<({String key, int size})>> letters(String library, TitleQuery q) async {
    final base = {...await _query(library, q.copyWith(sort: Sort.title)), 'Fields': null}..removeWhere((_, v) => v == null);
    return api.cached(_server, '${_server.id}/${_server.userId}/letters?${jsonEncode(base)}', () async {
      final sizes = await [_count({...base, 'NameLessThan': 'A'}), for (final l in _letters) _count({...base, 'NameStartsWith': l})].wait;
      final keys = ['#', ..._letters];
      return [for (var i = 0; i < keys.length; i++) if (sizes[i] > 0) (key: keys[i], size: sizes[i])];
    });
  }

  @override
  Future<Paged<Item>> collection(String id, [PageRange? page]) async => _paged(await _list('/Items', {'ParentId': id, 'SortBy': 'PremiereDate,SortName', ..._paging(page)}), page);

  @override
  Future<Paged<Item>> playlists([PageRange? page]) async =>
      _paged(await _list('/Items', {'IncludeItemTypes': 'Playlist', 'Recursive': true, 'MediaTypes': 'Video', 'SortBy': 'SortName', ..._paging(page)}), page);

  @override
  Future<Paged<Item>> playlist(String id, [PageRange? page]) async => _paged(await _list('/Playlists/$id/Items', _paging(page)), page);

  @override
  Future<Item?> item(String id) async {
    Json j;
    try {
      j = await _details(id);
    } on ServerError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
    var out = choices.apply(convert.item(j));
    if (out.kind == Kind.movie || out.kind == Kind.episode) {
      final found = await _markers(id, out.duration ?? 0);
      if (found.isNotEmpty) out = out.copyWith(markers: found);
    }
    if (out.kind == Kind.show) {
      try {
        final next = jsonList((await _list('/Shows/NextUp', {'SeriesId': id, 'Limit': 1}))['Items']).firstOrNull;
        if (next != null) out = out.copyWith(next: convert.item(next));
      } catch (_) {}
    }
    return out;
  }

  @override
  Future<List<Item>> children(String id) async {
    final parent = await _details(id);
    if (parent['Type'] == 'Series') return _items('/Shows/$id/Seasons');
    if (parent['Type'] == 'Season' && parent['SeriesId'] != null) return _items('/Shows/${parent['SeriesId']}/Episodes', {'SeasonId': id});
    return _items('/Items', {'ParentId': id});
  }

  @override
  Future<List<MediaRow>> related(String id) async {
    final items = await _items('/Items/$id/Similar', {'Limit': 24});
    return items.isEmpty ? [] : [rowOf('similar', _t('hub.similar'), items)];
  }

  @override
  Future<List<MediaRow>> search(String text) async {
    final items = await _items('/Items', {'searchTerm': text, 'Recursive': true, 'IncludeItemTypes': 'Movie,Series,Episode,BoxSet', 'Limit': 60});
    final groups = <Kind, List<Item>>{};
    for (final i in items) {
      (groups[i.kind] ??= []).add(i);
    }
    return [for (final e in groups.entries) rowOf('search.${e.key.name}', e.key.name, e.value)];
  }

  @override
  Future<void> setWatched(String id, bool watched) async {
    await _server.send(watched ? 'POST' : 'DELETE', '/UserPlayedItems/$id', params: {'userId': _server.userId});
    _server.cache.clear();
  }

  @override
  ImageSource image(ArtRef ref, int w, int h, {bool blur = false, bool logo = false}) => api.imageSource(_server, ref, w, h, blur: blur, logo: logo);
}
