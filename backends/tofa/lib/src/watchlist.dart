// The profile's Tofa Watchlist on the connected media server. Items carry
// `tmdb://<movie|tv>/<id>` GUIDs; local library copies are resolved via
// POST /api/v1/media/by-tmdb/batch.

import 'dart:math';

import 'package:oriel_media/oriel_media.dart';

import 'client.dart';
import 'convert.dart' as convert;

const _maxAge = Duration(minutes: 1);
const _pageSize = 100;
const _batchSize = 200;

class TofaWatchlist implements Watchlist {
  TofaWatchlist(this.server);
  final Server server;

  @override
  String get service => server.name;

  @override
  final Signal<int> version = Signal(0);
  final _clock = Stopwatch()..start();
  ({Duration at, Future<List<Json>> items})? _cached;

  Future<List<Json>> _all() {
    final now = _clock.elapsed;
    final c = _cached;
    if (c != null && now - c.at < _maxAge) return c.items;
    final future = () async {
      final all = <Json>[];
      for (var page = 1;; page++) {
        final r = await server.get('/users/me/watchlist', {'page': page, 'per_page': _pageSize});
        if (r is List) {
          all.addAll([for (final e in r) e as Json]);
          return all;
        }
        final map = r as Map;
        final batch = jsonList(map['items']);
        all.addAll(batch);
        final total = jsonInt(map['total']) ?? all.length;
        if (batch.isEmpty || all.length >= total) return all;
      }
    }();
    _cached = (at: now, items: future);
    future.then((_) {}, onError: (_) {
      if (identical(_cached?.items, future)) _cached = null;
    });
    return future;
  }

  void forget() {
    _cached = null;
    version.value++;
  }

  @override
  Future<List<Item>> items() async => [for (final w in await _all()) convert.watchlistItem(w)];

  @override
  Future<Map<String, Item>> copies(List<String> guids) async {
    final parsed = <({String guid, String mediaType, int tmdbId})>[];
    for (final g in guids) {
      final p = convert.parseTmdbGuid(g);
      if (p != null) parsed.add((guid: g, mediaType: p.mediaType, tmdbId: p.tmdbId));
    }
    if (parsed.isEmpty) return const {};

    final known = {
      for (final w in await _all()) ?convert.tmdbGuid(w['media_type'], w['tmdb_id']): w,
    };
    final found = <String, Item>{};
    for (var i = 0; i < parsed.length; i += _batchSize) {
      final chunk = parsed.sublist(i, min(i + _batchSize, parsed.length));
      final r = await server.send('POST', '/media/by-tmdb/batch', body: {
        'items': [for (final e in chunk) {'tmdb_id': e.tmdbId, 'media_type': e.mediaType}],
      }) as Map;
      for (final res in jsonList(r['results'])) {
        final mediaId = res['media_id'] as String?;
        final guid = convert.tmdbGuid(res['media_type'], res['tmdb_id']);
        if (mediaId == null || guid == null) continue;
        final listed = known[guid];
        found[guid] = listed != null
            ? convert.watchlistItem({...listed, 'media_id': mediaId})
            : Item(
                id: mediaId,
                kind: res['media_type'] == 'tv' ? Kind.show : Kind.movie,
                title: '',
                guid: guid,
                art: Artwork(image: res['poster_path'] is String ? ArtRef(res['poster_path'] as String) : null),
              );
      }
    }
    return found;
  }

  @override
  bool accepts(String? guid) => convert.parseTmdbGuid(guid) != null;

  @override
  Future<bool> has(String? guid) async {
    if (!accepts(guid)) return false;
    return (await _all()).any((w) => convert.tmdbGuid(w['media_type'], w['tmdb_id']) == guid);
  }

  @override
  Future<void> set(String guid, bool on) async {
    final p = convert.parseTmdbGuid(guid);
    if (p == null) return;
    final path = '/users/me/watchlist/content/${p.mediaType}/${p.tmdbId}';
    if (on) {
      await server.send('POST', path, body: const <String, Object?>{});
    } else {
      await server.send('DELETE', path);
    }
    forget();
  }

  @override
  Future<Item?> details(String guid) async {
    final p = convert.parseTmdbGuid(guid);
    if (p == null) return null;
    try {
      final d = (await server.get('/discovery/detail/${p.mediaType}/${p.tmdbId}')) as Json;
      return convert.discoveryDetailItem(guid, p.mediaType, d);
    } on ServerError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }
}
