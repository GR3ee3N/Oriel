// A Silo server as a Provider, for the picked profile. Rows reuse Plex's hub
// ids where they mean the same thing, so they share their titles; the
// server names its other rows itself.

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'api.dart' as api;
import 'catalog.dart' as catalog;
import 'client.dart';
import 'convert.dart' as convert;
import 'playback.dart';

typedef Text = String Function(String key, [Map<String, Object> vars]);

/// Mixed libraries hold movies and shows; they browse as one.
const _kinds = {'movies': LibraryKind.movie, 'series': LibraryKind.show, 'mixed': LibraryKind.movie};
const _scopes = {'movies': 'movie', 'series': 'series', 'mixed': 'video'};

const _sorts = {
  Sort.title: {'sort': 'title', 'order': 'asc'},
  Sort.added: {'sort': 'added_at', 'order': 'desc'},
  Sort.released: {'sort': 'release_date', 'order': 'desc'},
  Sort.rating: {'sort': 'rating_imdb', 'order': 'desc'},
  Sort.watched: {'sort': 'date_viewed', 'order': 'desc'},
  Sort.duration: {'sort': 'runtime', 'order': 'desc'},
};

/// Silo's own rows with an id the interface knows.
const _rows = {'continue_watching': 'home.continue', 'next_up': 'home.ondeck'};

/// Titles a listing holds when it isn't paged.
const _most = 100;

/// The home layout carries the cards of at most this many sections; the rest
/// are asked for one by one.
const _included = 4;

Item _collection(Json c) => Item(
      id: c['id'] as String,
      kind: Kind.collection,
      title: c['title'] as String? ?? '',
      count: (c['item_count'] as num?)?.toInt(),
      art: Artwork(image: api.art(c['poster_url'], c['poster_thumbhash'])),
    );

typedef _Library = ({String id, String title, LibraryKind kind, String scope});

class SiloProvider implements Provider {
  SiloProvider(this._server, this._t, {TrackChoices? choices}) : choices = choices ?? TrackChoices();

  final Server _server;
  final Text _t;
  final TrackChoices choices;

  @override
  late final SiloPlayback playback = SiloPlayback(_server, choices: choices);

  @override
  Watchlist? get watchlist => null;

  @override
  ServerInfo get server => ServerInfo(id: _server.id, name: _server.name, local: _server.local, address: _server.address);

  // Silo names media by paths from the server's root; the proxy adds the session's headers.
  @override
  MediaSource mediaSource() {
    _server.login.updateMedia = () => _server.media.updateHeaders(_server.mediaHeaders);
    return _server.media;
  }

  // Silo has no playlists, and track choices stay on this box.
  @override
  Features get features => const Features(hdrFilter: true, savedTracks: false, collections: true);

  Future<List<_Library>> _libraries() async {
    final r = (await api.get(_server, '/user/libraries')) as Map;
    final list = jsonList(r['items'])..sort((a, b) => ((a['sort_order'] as num?) ?? 0).compareTo((b['sort_order'] as num?) ?? 0));
    return [
      for (final l in list)
        if (_kinds[l['type']] case final kind?) (id: l['id'] as String, title: l['name'] as String? ?? '', kind: kind, scope: _scopes[l['type']]!),
    ];
  }

  Future<String> _scope(String library) async =>
      library.isEmpty ? 'video' : (await _libraries()).where((l) => l.id == library).firstOrNull?.scope ?? 'video';

  /// A row of the server's: its cards, or the collections it shows.
  MediaRow _section(Json s, [String? library]) {
    final known = _rows[s['section_type']];
    final id = known ?? 'silo.${s['id']}';
    final title = known != null ? _t('hub.$known') : s['title'] as String? ?? '';
    if (s['section_type'] == 'collection_posters') return MediaRow(id: id, title: title, type: Kind.collection, items: jsonList(s['collections']).map(_collection).toList());
    return rowOf(id, title, [for (final i in jsonList(s['items'])) convert.item(i, library)]);
  }

  /// A library listing's request: its order, filters and scope.
  Future<Json> _body(String library, TitleQuery q) async {
    final f = q.filters;
    final rules = [
      if (q.unwatched) {'field': 'watched', 'op': 'is', 'value': false},
      if (f[FilterField.genre] case final g?) {'field': 'genre', 'op': 'is', 'value': g},
      if (f[FilterField.year] case final y?) {'field': 'decade', 'op': 'is', 'value': int.parse(y)},
      if (f[FilterField.contentRating] case final r?) {'field': 'content_rating', 'op': 'is', 'value': r},
      if (f[FilterField.resolution] case final r?) {'field': 'resolution', 'op': 'is', 'value': r},
      if (f[FilterField.hdr] != null) {'field': 'hdr', 'op': 'is', 'value': true},
    ];
    return {
      'source': q.person != null ? 'person' : (q.collection != null ? 'library_collection' : 'query'),
      if (library.isNotEmpty) 'library_id': library,
      'person_id': ?q.person,
      'collection_id': ?q.collection,
      'type': await _scope(library),
      'groups': rules.isEmpty ? [] : [{'match': 'all', 'rules': rules}],
      'match': 'all',
      ..._sorts[q.sort]!,
    };
  }

  /// Titles from the page's start, as many as it holds.
  Future<Paged<Item>> _browse(Json request, PageRange? page, [String? library]) =>
      catalog.browse(_server, request, page?.start ?? 0, page?.size ?? _most, library);

  /// Silo's own id for a season id of the model, or the id itself.
  Future<String> _realId(String id) async {
    final s = convert.seasonOf(id);
    if (s == null) return id;
    return (await catalog.seasons(_server, s.show)).list.where((x) => x['season_number'] == s.number).firstOrNull?['content_id'] as String? ?? id;
  }

  @override
  Future<List<Library>> libraries() async => [for (final l in await _libraries()) Library(id: l.id, title: l.title, kind: l.kind)];

  @override
  void invalidate() => _server.cache.clear();

  @override
  Future<List<MediaRow>> home() async {
    final r = (await api.get(_server, '/home/layout', {'include_items': _included, 'item_limit': 24, ...api.widths})) as Map;
    final included = {for (final s in jsonList(r['included_sections'])) s['id']: s};
    final all = await [
      for (final s in jsonList(r['sections']))
        if (included[s['id']] case final known?)
          Future<Json?>.value(known)
        else
          api.get(_server, '/home/sections/${s['id']}/items', {'item_limit': 24, ...api.widths}).then<Json?>((v) => (v as Map).cast(), onError: (Object e) {
            log('home: section ${s['id']}: $e');
            return null;
          }),
    ].wait;
    return [for (final s in all) if (s != null) _section(s)].where((x) => x.items.isNotEmpty).toList();
  }

  @override
  Future<List<MediaRow>> libraryRows(String library) async {
    final r = (await api.get(_server, '/library/$library/sections', {'item_limit': 24, ...api.widths})) as Map;
    return [for (final s in jsonList(r['sections'])) _section(s, library)].where((x) => x.items.isNotEmpty).toList();
  }

  @override
  Future<Paged<Item>> titles(String library, TitleQuery q, [PageRange? page]) async => _browse(await _body(library, q), page, library.isEmpty ? null : library);

  @override
  Future<List<Choice>> filterValues(String library, FilterField field) async {
    final type = await _scope(library);
    if (field == FilterField.year) {
      // Silo lists no years; the oldest and newest title bound the decades.
      Future<int?> edge(String order) async {
        final r = (await api.query(_server, '/catalog/query', {if (library.isNotEmpty) 'library_id': library, 'type': type, 'sort': 'year', 'order': order, 'limit': 1, 'skip_total': true})) as Map;
        return (jsonList(r['items']).firstOrNull?['year'] as num?)?.toInt();
      }

      final (first, last) = await (edge('asc'), edge('desc')).wait;
      if (first == null || last == null || first == 0 || last == 0) return [];
      return [for (var d = last ~/ 10 * 10; d >= first ~/ 10 * 10; d -= 10) Choice('$d', '${d}s')];
    }
    final v = (await api.get(_server, '/catalog/filters', {'library_id': library.isEmpty ? null : library, 'type': type, 'skip_technical': field != FilterField.resolution})) as Map;
    return switch (field) {
      FilterField.genre => [for (final g in (v['genres'] as List? ?? const [])) Choice('$g', '$g')],
      FilterField.resolution => [for (final r in ((v['technical'] as Map?)?['resolutions'] as List? ?? const [])) Choice('$r', '$r'.toUpperCase())],
      _ => [for (final r in (v['content_ratings'] as List? ?? const [])) Choice('$r', ageRatingLabel(parseAgeRating('$r')))]..sort((a, b) => compareNatural(a.title, b.title)),
    };
  }

  @override
  Future<List<({String key, int size})>> letters(String library, TitleQuery q) async {
    final b = await _body(library, q.copyWith(sort: Sort.title));
    final r = (await api.query(_server, '/catalog/letters', {if (library.isNotEmpty) 'library_id': library, 'groups': b['groups'], 'match': b['match'], 'type': b['type'], 'order': 'asc'})) as Map;
    return [for (final l in jsonList(r['letters'])) (key: l['letter'] as String, size: (l['count'] as num).toInt())];
  }

  @override
  Future<Paged<Item>> collections(String library, [PageRange? page]) async {
    final r = (await api.get(_server, '/library/$library/collections', api.widths)) as Map;
    final all = jsonList(r['collections']).map(_collection).toList();
    final start = (page?.start ?? 0).clamp(0, all.length);
    return Paged(all.length, all.sublist(start, page == null ? all.length : (start + page.size).clamp(start, all.length)));
  }

  @override
  Future<Paged<Item>> collection(String id, [PageRange? page]) => _browse(catalog.collectionRequest(id), page);

  @override
  Future<Paged<Item>> playlists([PageRange? page]) async => const Paged(0, []);

  @override
  Future<Paged<Item>> playlist(String id, [PageRange? page]) async => const Paged(0, []);

  @override
  Future<Item?> item(String id) async {
    final s = convert.seasonOf(id);
    if (s != null) {
      try {
        return (await catalog.seasons(_server, s.show)).items.where((x) => x.number == s.number).firstOrNull;
      } on ServerError catch (e) {
        if (e.status == 404) return null;
        rethrow;
      }
    }
    Json j;
    try {
      j = await catalog.detail(_server, id);
    } on ServerError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
    var out = choices.apply(convert.item(j));
    final versions = out.versions;
    if (versions != null && versions.isNotEmpty) {
      Json? watch;
      try {
        watch = ((await api.get(_server, '/watch/$id')) as Map).cast();
      } catch (_) {}
      final files = jsonList(watch?['versions']);
      Json? fileOf(String id) => files.where((w) => w['file_id'] == id).firstOrNull;
      final first = fileOf(versions.first.id);
      final found = first == null ? const <Marker>[] : convert.segmentMarkers(jsonList(first['marker_segments']), versions.first.duration ?? out.duration ?? 0);
      out = out.copyWith(
        versions: [for (final v in versions) v.copyWith(thumbs: fileOf(v.id)?['trickplay_available'] == true)],
        markers: found.isEmpty ? null : found,
      );
    }
    final next = j['play_content_id'] as String?;
    if (out.kind == Kind.show && next != null) {
      try {
        out = out.copyWith(next: convert.item(await catalog.detail(_server, next)));
      } catch (_) {}
    }
    return out;
  }

  @override
  Future<List<Item>> children(String id) async {
    final s = convert.seasonOf(id);
    if (s != null) {
      final parent = (await catalog.seasons(_server, s.show)).items.where((x) => x.number == s.number).firstOrNull;
      return parent == null ? [] : catalog.episodes(_server, s.show, parent);
    }
    final j = await catalog.detail(_server, id);
    return j['type'] == 'series' ? (await catalog.seasons(_server, id)).items : [];
  }

  @override
  Future<List<MediaRow>> related(String id) async {
    if (convert.seasonOf(id) != null) return [];
    List<Json> items;
    try {
      items = jsonList(((await api.get(_server, '/recommendations/similar/$id', {'limit': 24, ...api.widths})) as Map)['items']);
    } catch (_) {
      return [];
    }
    return items.isEmpty ? [] : [rowOf('similar', _t('hub.similar'), [for (final i in items) convert.item(i)])];
  }

  @override
  Future<List<MediaRow>> search(String text) async {
    Future<List<Item>> find(String type) async =>
        [for (final i in jsonList(((await api.get(_server, '/catalog', {'q': text, 'type': type, 'limit': 40, 'skip_total': true, ...api.widths})) as Map)['items'])) convert.item(i)];
    final (titles, episodes) = await (find('video'), find('episode')).wait;
    final groups = <Kind, List<Item>>{};
    for (final i in [...titles, ...episodes]) {
      (groups[i.kind] ??= []).add(i);
    }
    return [for (final e in groups.entries) rowOf('search.${e.key.name}', e.key.name, e.value)];
  }

  @override
  Future<void> setWatched(String id, bool watched) async {
    await _server.send(watched ? 'POST' : 'DELETE', '/watched/${await _realId(id)}');
    _server.cache.clear();
  }

  @override
  ImageSource? image(ArtRef ref, int w, int h, {bool blur = false, bool logo = false}) => api.imageSource(_server, ref, blur: blur);
}
