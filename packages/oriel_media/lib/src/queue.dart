// Client-side play queue orders for backends without server-managed queues
// (Jellyfin, Silo). Keeps a bounded LRU map of orders so long sessions do not
// grow unboundedly.

import 'dart:collection';
import 'dart:math';

import 'convert.dart' show shuffle;

typedef QueueOrder<T> = ({List<T> entries, bool shuffled});

/// Bounded LRU cache of client-side queue orders and windowing math.
class LocalQueue<T> {
  LocalQueue({this.maxOrders = 16, this.window = 25});

  final int maxOrders;
  final int window;
  final _orders = LinkedHashMap<String, QueueOrder<T>>();

  int get length => _orders.length;

  /// Return the cached order for [id], or build and cache it with [load].
  Future<QueueOrder<T>> order(String id, Future<List<T>> Function(String kind, String ref) load) async {
    final existing = _orders.remove(id);
    if (existing != null) {
      _orders[id] = existing;
      return existing;
    }
    final at = id.indexOf(':');
    if (at <= 0) throw StateError('unknown play queue $id');
    final kind = id.substring(0, at), ref = id.substring(at + 1);
    final entries = await load(kind, ref);
    return put(id, (entries: entries, shuffled: false));
  }

  /// Create a shuffled copy of [baseId]'s order under a fresh `shuffle:` id.
  Future<String> shuffled(String baseId, Future<List<T>> Function(String kind, String ref) load) async {
    final base = await order(baseId, load);
    final id = 'shuffle:${_id()}';
    put(id, (entries: shuffle(base.entries), shuffled: true));
    return id;
  }

  QueueOrder<T> put(String id, QueueOrder<T> value) {
    _orders.remove(id);
    _orders[id] = value;
    while (_orders.length > maxOrders) {
      _orders.remove(_orders.keys.first);
    }
    return value;
  }

  /// The window slice around [at], clamped cleanly even for out-of-range indexes.
  ({int start, List<T> slice}) slice(QueueOrder<T> order, int at) {
    final start = min(max(0, at - window), order.entries.length);
    final end = min(order.entries.length, max(start, at + window + 1));
    return (start: start, slice: order.entries.sublist(start, end));
  }

  void clear() => _orders.clear();

  static String _id() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }
}
