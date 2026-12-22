// A Tofa server as a Provider, for the picked profile. Rows reuse Plex's hub
// ids where they mean the same thing, so they share their translated titles.

import 'dart:convert';
import 'dart:math';

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'api.dart' as api;
import 'client.dart';
import 'convert.dart' as convert;
import 'playback.dart';
import 'watchlist.dart';

typedef Text = String Function(String key, [Map<String, Object> vars]);

const _kinds = {'movie': LibraryKind.movie, 'tv': LibraryKind.show, 'mixed': LibraryKind.movie};

const _sorts = {
  Sort.title: {'sort': 'title', 'order': 'asc'},
  Sort.added: {'sort': 'added_at', 'order': 'desc'},
  Sort.released: {'sort': 'release_date', 'order': 'desc'},
  Sort.rating: {'sort': 'rating', 'order': 'desc'},
  Sort.watched: {'sort': 'last_watched', 'order': 'desc'},
  Sort.duration: {'sort': 'runtime', 'order': 'desc'},
};

const _resolutions = [Choice('uhd4k', '4K'), Choice('hd1080', '1080p'), Choice('720p', '720p'), Choice('sd', 'SD')];
final _letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split('');
const _defaultPageSize = 50;

class TofaProvider implements Provider {
  TofaProvider(this._server, this._t, {TrackChoices? choices}) : choices = choices ?? TrackChoices();

  final Server _server;
  final Text _t;
  final TrackChoices choices;

  @override
  late final TofaPlayback playback = TofaPlayback(_server, choices: choices);

  @override
  late final TofaWatchlist watchlist = TofaWatchlist(_server);

  @override
  ServerInfo get server => ServerInfo(id: _server.id, name: _server.name, local: _server.local, address: _server.address);

  @override
  MediaSource mediaSource() {
    _server.session.updateMedia = () => _server.media.updateHeaders(_server.mediaHeaders);
    return _server.media;
  }

  // Tofa collections span libraries, track choices stay on this box, and
  // GET /api/v1/media does not expose a content-rating filter.
  @override
  Features get features => const Features(hdrFilter: true, savedTracks: false, collections: false, contentRatingFilter: false);

  @override
  Future<List<Library>> libraries() async {
    final list = jsonList(await api.get(_server, '/libraries'))
      ..sort((a, b) => (jsonInt(a['sort_order']) ?? 0).compareTo(jsonInt(b['sort_order']) ?? 0));
    return [
      for (final l in list)
        if (_kinds[l['library_kind'] ?? l['media_type']] case final kind?)
          Library(id: l['id'] as String, title: l['name'] as String? ?? '', kind: kind),
    ];
  }

  @override
  void invalidate() {
    _server.cache.clear();
    watchlist.forget();
  }

  Future<List<Item>> _mediaPage(Params params, {String? library}) async {
    final r = (await api.get(_server, '/media', params)) as Map;
    return [for (final i in jsonList(r['items'])) convert.item(i, library: library)];
  }

  @override
  Future<List<MediaRow>> home() async {
    final libs = await libraries();
    final rows = await [
      api.get(_server, '/users/me/continue').then<MediaRow?>(
        (r) => rowOf('home.continue', _t('hub.home.continue'), [for (final c in jsonList(r)) convert.continueItem(c)]),
        onError: (Object e) {
          log('tofa: home continue: $e');
          return null;
        },
      ),
      for (final l in libs)
        _mediaPage({'library_id': l.id, 'sort': 'added_at', 'order': 'desc', 'per_page': 24, 'page': 1}, library: l.id).then<MediaRow?>(
          (items) => rowOf('latest.${l.id}', _t('rows.latestIn', {'library': l.title}), items),
          onError: (Object e) {
            log('tofa: home latest ${l.id}: $e');
            return null;
          },
        ),
      api.get(_server, '/users/me/suggested').then<MediaRow?>(
        (r) => rowOf('tofa.suggested', _t('hub.rediscover'), [for (final i in jsonList((r as Map)['items'])) convert.item(i)]),
        onError: (Object _) => null,
      ),
    ].wait;
    return [for (final r in rows) if (r != null && r.items.isNotEmpty) r];
  }

  @override
  Future<List<MediaRow>> libraryRows(String library) async {
    final rows = await [
      _mediaPage({'library_id': library, 'sort': 'added_at', 'order': 'desc', 'per_page': 24, 'page': 1}, library: library)
          .then<MediaRow?>((items) => rowOf('recentlyadded', _t('hub.recentlyadded'), items), onError: (Object _) => null),
      _mediaPage({'library_id': library, 'watched': 'unwatched', 'sort': 'rating', 'order': 'desc', 'per_page': 24, 'page': 1}, library: library)
          .then<MediaRow?>((items) => rowOf('topunwatched', _t('hub.topunwatched'), items), onError: (Object _) => null),
      _mediaPage({'library_id': library, 'sort': 'release_date', 'order': 'desc', 'per_page': 24, 'page': 1}, library: library)
          .then<MediaRow?>((items) => rowOf('recentlyreleased', _t('hub.recentlyreleased'), items), onError: (Object _) => null),
    ].wait;
    return [for (final r in rows) if (r != null && r.items.isNotEmpty) r];
  }

  Params _queryParams(String library, TitleQuery q) {
    final f = q.filters;
    final decade = f[FilterField.year] != null ? int.tryParse(f[FilterField.year]!) : null;
    final res = f[FilterField.resolution];
    final hdr = f[FilterField.hdr] != null;
    final quality = hdr
        ? (res == 'uhd4k' ? 'uhd4k_hdr' : 'hdr')
        : res;
    return {
      if (library.isNotEmpty) 'library_id': library,
      if (q.unwatched) 'watched': 'unwatched',
      if (f[FilterField.genre] case final g?) 'genre': g,
      if (decade != null) ...{'year_from': decade, 'year_to': decade + 9},
      if (quality != null) 'quality': quality,
      if (q.person case final p?) 'cast': p,
      ..._sorts[q.sort]!,
    };
  }

  /// Tofa paginates by 1-based `page` + `per_page`; stitch 1-2 pages to honour
  /// arbitrary `(start, size)` ranges (e.g. after A–Z jumps).
  @override
  Future<Paged<Item>> titles(String library, TitleQuery q, [PageRange? page]) async {
    if (q.collection != null) return collection(q.collection!, page);
    final base = _queryParams(library, q);
    if (page != null && page.size == 0) {
      final r = (await api.get(_server, '/media', {...base, 'page': 1, 'per_page': 1})) as Map;
      return Paged(jsonInt(r['total']) ?? 0, const []);
    }
    final start = page?.start ?? 0;
    final size = page?.size ?? _defaultPageSize;
    final perPage = size.clamp(1, 100);
    final firstPage = (start ~/ perPage) + 1;
    final offsetInFirst = start % perPage;
    final endIndex = start + size;
    final lastPage = ((endIndex - 1) ~/ perPage) + 1;

    final replies = await [
      for (var p = firstPage; p <= lastPage; p++)
        api.get(_server, '/media', {...base, 'page': p, 'per_page': perPage}).then((r) => r as Map),
    ].wait;
    final total = jsonInt(replies.first['total']) ?? 0;
    final combined = [
      for (final r in replies)
        for (final i in jsonList(r['items'])) convert.item(i, library: library.isEmpty ? null : library),
    ];
    if (offsetInFirst >= combined.length) return Paged(total, const []);
    return Paged(total, combined.sublist(offsetInFirst, min(offsetInFirst + size, combined.length)));
  }

  @override
  Future<List<Choice>> filterValues(String library, FilterField field) async {
    if (field == FilterField.contentRating) return const [];
    final facets = (await api.get(_server, '/media/facets', {if (library.isNotEmpty) 'library_id': library})) as Map;
    switch (field) {
      case FilterField.genre:
        return [
          for (final g in jsonList(facets['genres']))
            if (g['value'] is String) Choice(g['value'] as String, g['value'] as String),
        ];
      case FilterField.year:
        final years = facets['years'] as Map?;
        final first = jsonInt(years?['min']), last = jsonInt(years?['max']);
        if (first == null || last == null || first <= 0 || last <= 0) return const [];
        return [for (var d = last ~/ 10 * 10; d >= first ~/ 10 * 10; d -= 10) Choice('$d', '${d}s')];
      case FilterField.resolution:
        final tokens = {for (final q in jsonList(facets['quality'])) (q['value'] as String? ?? '').toLowerCase()};
        if (tokens.isEmpty) return _resolutions;
        final matched = _resolutions.where((r) => tokens.contains(r.key)).toList();
        return matched.isEmpty ? _resolutions : matched;
      default:
        return const [];
    }
  }

  Future<int> _count(Params params) async {
    final r = (await _server.get('/media', {...params, 'page': 1, 'per_page': 1})) as Map;
    return jsonInt(r['total']) ?? 0;
  }

  @override
  Future<List<({String key, int size})>> letters(String library, TitleQuery q) async {
    // Use facets directly when no filters narrow the library.
    if (!q.unwatched && q.filters.isEmpty && q.person == null && q.collection == null) {
      final facets = (await api.get(_server, '/media/facets', {if (library.isNotEmpty) 'library_id': library})) as Map;
      final raw = jsonList(facets['letters']);
      if (raw.isNotEmpty) {
        return [
          for (final l in raw)
            if (l['value'] is String && (jsonInt(l['count']) ?? 0) > 0) (key: l['value'] as String, size: jsonInt(l['count'])!),
        ];
      }
    }
    // Filtered view: count each letter and cache together as one entry (like Jellyfin).
    final base = _queryParams(library, q.copyWith(sort: Sort.title));
    return api.cached(_server, '${_server.id}/${_server.profile ?? ''}/letters?${jsonEncode(base)}', () async {
      final keys = ['#', ..._letters];
      final sizes = await [for (final k in keys) _count({...base, 'letter': k})].wait;
      return [for (var i = 0; i < keys.length; i++) if (sizes[i] > 0) (key: keys[i], size: sizes[i])];
    });
  }

  @override
  Future<Paged<Item>> collections(String library, [PageRange? page]) async => const Paged(0, []);

  @override
  Future<Paged<Item>> collection(String id, [PageRange? page]) async {
    final r = (await api.get(_server, '/collections/$id')) as Map;
    final owned = [
      for (final i in jsonList(r['items']))
        if (convert.ownedDiscoveryItem(i) case final item?) item,
    ];
    final start = (page?.start ?? 0).clamp(0, owned.length);
    return Paged(owned.length, owned.sublist(start, page == null ? owned.length : (start + page.size).clamp(start, owned.length)));
  }

  @override
  Future<Paged<Item>> playlists([PageRange? page]) async => const Paged(0, []);

  @override
  Future<Paged<Item>> playlist(String id, [PageRange? page]) async => const Paged(0, []);

  Future<Item> _enrichWithQuickView(Item base) async {
    final versions = base.versions;
    if (versions == null || versions.isEmpty) return base;
    final primaryFileId = versions.first.file?.id;
    if (primaryFileId == null) return base;
    Json? qv;
    try {
      qv = ((await api.get(_server, '/media/$primaryFileId/quickview')) as Map).cast();
    } catch (_) {
      return base;
    }
    final duration = versions.first.duration ?? base.duration ?? 0;
    final markers = convert.quickviewMarkers(jsonList(qv['segments']), duration);
    final chapters = convert.quickviewChapters(primaryFileId, jsonList(qv['chapters']));
    final hasThumbs = jsonList(qv['levels']).any((l) => (jsonInt(l['frame_count']) ?? 0) > 0);
    return base.copyWith(
      versions: [
        versions.first.copyWith(thumbs: versions.first.thumbs || hasThumbs),
        ...versions.skip(1),
      ],
      markers: markers.isEmpty ? null : markers,
      chapters: chapters.isEmpty ? null : chapters,
    );
  }

  @override
  Future<Item?> item(String id) async {
    final sRef = convert.seasonOf(id);
    if (sRef != null) {
      try {
        final detail = (await api.get(_server, '/media/${sRef.showId}', {'local_images': true})) as Json;
        final fileIds = convert.fileIds([
          for (final s in jsonList(detail['seasons']))
            if (s['id'] == sRef.seasonUuid) ...jsonList(s['episodes']),
        ]);
        final progress = await api.progress(_server, fileIds);
        return convert.seasonsOf(detail, progress).where((x) => x.id == id).firstOrNull;
      } on ServerError catch (e) {
        if (e.status == 404) return null;
        rethrow;
      }
    }

    final eRef = convert.episodeOf(id);
    if (eRef != null) {
      try {
        final detail = (await api.get(_server, '/media/${eRef.showId}', {'local_images': true})) as Json;
        for (final s in jsonList(detail['seasons'])) {
          final match = jsonList(s['episodes']).where((ep) => ep['id'] == eRef.episodeUuid).firstOrNull;
          if (match != null) {
            final progress = await api.progress(_server, convert.fileIds([match]));
            final epItem = convert.episodesOf(detail, s, progress).where((x) => x.id == id).firstOrNull;
            if (epItem == null) return null;
            return await _enrichWithQuickView(choices.apply(epItem));
          }
        }
        return null;
      } on ServerError catch (e) {
        if (e.status == 404) return null;
        rethrow;
      }
    }

    Json detail;
    try {
      detail = (await api.get(_server, '/media/$id', {'local_images': true})) as Json;
    } on ServerError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }

    final fileIds = convert.fileIds([
      detail,
      for (final s in jsonList(detail['seasons'])) ...jsonList(s['episodes']),
    ]);
    final progress = await api.progress(_server, fileIds);
    var out = choices.apply(convert.item(detail, progressByFile: progress));

    if (out.kind == Kind.movie) {
      out = await _enrichWithQuickView(out);
    } else if (out.kind == Kind.show && detail['next_up'] is Map) {
      final next = detail['next_up'] as Map;
      final epUuid = next['episode_id'] as String?;
      final sUuid = next['season_id'] as String?;
      if (epUuid != null) {
        final seasonJson = jsonList(detail['seasons']).where((s) => s['id'] == sUuid).firstOrNull;
        if (seasonJson != null) {
          final nextEp = convert.episodesOf(detail, seasonJson, progress).where((e) => e.id == convert.episodeId(id, epUuid)).firstOrNull;
          if (nextEp != null) out = out.copyWith(next: nextEp);
        }
      }
    }
    return out;
  }

  @override
  Future<List<Item>> children(String id) async {
    final sRef = convert.seasonOf(id);
    if (sRef != null) {
      final detail = (await api.get(_server, '/media/${sRef.showId}', {'local_images': true})) as Json;
      final seasonJson = jsonList(detail['seasons']).where((s) => s['id'] == sRef.seasonUuid).firstOrNull;
      if (seasonJson == null) return const [];
      final progress = await api.progress(_server, convert.fileIds(jsonList(seasonJson['episodes'])));
      return convert.episodesOf(detail, seasonJson, progress);
    }
    final detail = (await api.get(_server, '/media/$id', {'local_images': true})) as Json;
    if (detail['media_type'] != 'tv') return const [];
    final fileIds = convert.fileIds([for (final s in jsonList(detail['seasons'])) ...jsonList(s['episodes'])]);
    final progress = await api.progress(_server, fileIds);
    return convert.seasonsOf(detail, progress);
  }

  @override
  Future<List<MediaRow>> related(String id) async {
    if (convert.seasonOf(id) != null || convert.episodeOf(id) != null) return const [];
    try {
      final r = (await api.get(_server, '/media/$id/similar')) as Map;
      final items = [for (final i in jsonList(r['owned'])) convert.item(i)];
      return items.isEmpty ? const [] : [rowOf('similar', _t('hub.similar'), items)];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<MediaRow>> search(String text) async {
    final r = (await api.get(_server, '/search', {
      'q': text,
      'limit': 40,
      'collection_limit': 20,
      'discover_limit': 0,
      'actor_limit': 0,
      'local_images': true,
    })) as Map;
    final groups = <Kind, List<Item>>{};
    for (final raw in jsonList(r['movies'])) {
      final it = convert.item(raw);
      (groups[it.kind] ??= []).add(it);
    }
    final cols = [for (final c in jsonList(r['collections'])) convert.collectionSummary(c)];
    if (cols.isNotEmpty) groups[Kind.collection] = cols;
    return [for (final e in groups.entries) rowOf('search.${e.key.name}', e.key.name, e.value)];
  }

  @override
  Future<void> setWatched(String id, bool watched) async {
    final sRef = convert.seasonOf(id);
    if (sRef != null) {
      await _server.send('PUT', '/seasons/${sRef.seasonUuid}/watched', body: {'watched': watched});
      _server.cache.clear();
      return;
    }
    final eRef = convert.episodeOf(id);
    if (eRef != null) {
      final detail = (await api.get(_server, '/media/${eRef.showId}')) as Json;
      final fileIds = convert.fileIds([
        for (final s in jsonList(detail['seasons']))
          for (final ep in jsonList(s['episodes']))
            if (ep['id'] == eRef.episodeUuid) ep,
      ]);
      for (final fid in fileIds) {
        await _server.send('PUT', '/media/$fid/watched', body: {'watched': watched});
      }
      _server.cache.clear();
      return;
    }
    final detail = (await api.get(_server, '/media/$id')) as Json;
    if (detail['media_type'] == 'tv') {
      await _server.send('PUT', '/shows/$id/watched', body: {'watched': watched});
    } else {
      for (final fileId in convert.fileIds([detail])) {
        await _server.send('PUT', '/media/$fileId/watched', body: {'watched': watched});
      }
    }
    _server.cache.clear();
  }

  @override
  ImageSource? image(ArtRef ref, int w, int h, {bool blur = false, bool logo = false}) => api.imageSource(_server, ref, w, h, blur: blur);
}
