/// A short-lived cache for a server's replies, so returning to a screen
/// reuses them. A failed request is not kept.
class ReplyCache {
  /// Replies are reused for a minute.
  static const maxAge = Duration(minutes: 1);

  /// Bound cached replies during fast browsing on small-RAM boxes.
  static const maxEntries = 64;

  // Monotonic clock so NTP jumps on boxes without RTC batteries don't distort TTLs.
  final _clock = Stopwatch()..start();

  // Entries stay in least-recently-used order, oldest access first.
  final _entries = <String, ({Duration at, Future<Object?> value})>{};

  /// The reply stored under [key] if it is fresh, else [load]'s.
  Future<T> cached<T>(String key, Future<T> Function() load) {
    final now = _clock.elapsed;
    final hit = _entries[key];
    if (hit != null && now - hit.at < maxAge) {
      _entries.remove(key);
      _entries[key] = hit;
      return hit.value.then((v) => v as T);
    }
    _entries.removeWhere((_, e) => now - e.at >= maxAge);
    final value = load();
    _entries.remove(key);
    while (_entries.length >= maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    _entries[key] = (at: now, value: value);
    // Only this request's own entry goes: a newer one under the key stays.
    value.then((_) {}, onError: (_) {
      if (identical(_entries[key]?.value, value)) _entries.remove(key);
    });
    return value;
  }

  /// Drop every reply, after changes such as playback or watched state.
  void clear() => _entries.clear();
}
