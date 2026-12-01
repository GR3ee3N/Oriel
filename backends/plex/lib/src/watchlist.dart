// The profile's Plex Watchlist on plex.tv. Items are plex.tv metadata; a copy
// in the current server's libraries is found by guid.

import 'package:oriel_media/oriel_media.dart';

import 'client.dart';
import 'convert.dart';

const _discover = 'https://discover.provider.plex.tv';
const _maxAge = Duration(minutes: 1);
// plex.tv refuses pages larger than 100.
const _page = 100;
// Guids per lookup; the server accepts a comma-separated list.
const _batch = 50;

/// plex.tv's key for an item is the last part of its guid.
String _discoverKey(String guid) => guid.split('/').last;

class PlexWatchlist implements Watchlist {
  PlexWatchlist(this.server, this.token);
  final Server server;

  /// The profile's plex.tv token.
  final String Function() token;

  @override
  final Signal<int> version = Signal(0);
  ({DateTime at, Future<List<Json>> items})? _cached;

  Future<List<Json>> _all() {
    final c = _cached;
    if (c != null && DateTime.now().difference(c.at) < _maxAge) return c.items;
    final items = () async {
      final all = <Json>[];
      for (var start = 0;; start += _page) {
        final body = await request('$_discover/library/sections/watchlist/all', token: token(), params: {'X-Plex-Container-Start': start, 'X-Plex-Container-Size': _page, 'sort': 'watchlistedAt:desc'});
        final mc = (body['MediaContainer'] as Map).cast<String, dynamic>();
        final page = [for (final m in (mc['Metadata'] as List? ?? const [])) (m as Map).cast<String, dynamic>()];
        all.addAll(page);
        if (page.isEmpty || all.length >= ((mc['totalSize'] as int?) ?? 0)) return all;
      }
    }();
    _cached = (at: DateTime.now(), items: items);
    items.then((_) {}, onError: (_) => _cached = null);
    return items;
  }

  /// Clear the cached list, e.g. after a profile switch.
  void forget() {
    _cached = null;
    version.value++;
  }

  @override
  Future<List<Item>> items() async => (await _all()).map(item).toList();

  @override
  Future<Map<String, Item>> copies(List<String> guids) async {
    final found = <String, Item>{};
    final batches = [for (var i = 0; i < guids.length; i += _batch) guids.sublist(i, i + _batch > guids.length ? guids.length : i + _batch)];
    await Future.wait(batches.map((batch) async {
      final mc = await server.get('/library/all', {'guid': batch.join(',')});
      for (final m in (mc['Metadata'] as List? ?? const [])) {
        final j = (m as Map).cast<String, dynamic>();
        if (j['guid'] != null) found[j['guid'] as String] = item(j);
      }
    }));
    return found;
  }

  @override
  bool accepts(String? guid) => guid?.startsWith('plex://') ?? false;

  @override
  Future<bool> has(String? guid) async {
    if (!accepts(guid)) return false;
    return (await _all()).any((m) => m['guid'] == guid);
  }

  @override
  Future<void> set(String guid, bool on) async {
    await request('$_discover/actions/${on ? 'addToWatchlist' : 'removeFromWatchlist'}', method: 'PUT', token: token(), params: {'ratingKey': _discoverKey(guid)}, body: false);
    forget();
  }

  @override
  Future<Item?> details(String guid) async {
    final body = await request('$_discover/library/metadata/${_discoverKey(guid)}', token: token());
    final m = ((body['MediaContainer'] as Map)['Metadata'] as List?)?.firstOrNull as Map?;
    return m == null ? null : item(m.cast());
  }
}
