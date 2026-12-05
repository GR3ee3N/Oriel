// Windows of a play queue: joining a newly loaded window onto the loaded one
// and finding entries by their own ids.

import 'package:oriel_media/oriel_media.dart';

/// Join [got] onto [have] through an entry both contain, taking [got]'s copy
/// of entries in both; a window that shares none replaces the loaded one.
Queue merge(Queue have, Queue got) {
  if (have.id != got.id) return got;
  final ids = {for (final (i, e) in have.entries.indexed) e.entry: i};
  final shared = got.entries.indexWhere((e) => ids.containsKey(e.entry));
  if (shared < 0) return got;
  final start = have.start + ids[got.entries[shared].entry]! - shared;
  final first = have.start < start ? have.start : start;
  final entries = <int, QueueEntry>{};
  for (final (w, offset) in [(have, have.start), (got, start)]) {
    for (final (i, e) in w.entries.indexed) {
      entries[offset - first + i] = e;
    }
  }
  final keys = entries.keys.toList()..sort();
  return Queue(id: got.id, total: got.total, shuffled: got.shuffled, start: first < 0 ? 0 : first, entries: [for (final k in keys) entries[k]!]);
}

/// Index of the entry in the loaded window.
int indexOf(Queue q, String? entry) => entry == null ? -1 : q.entries.indexWhere((e) => e.entry == entry);

/// The entry after [entry], if it's loaded.
QueueEntry? after(Queue? q, String? entry) {
  if (q == null) return null;
  final i = indexOf(q, entry);
  return i >= 0 && i + 1 < q.entries.length ? q.entries[i + 1] : null;
}

/// 1-based position of the entry in the whole queue.
int? position(Queue q, String? entry) {
  final i = indexOf(q, entry);
  return i >= 0 ? q.start + i + 1 : null;
}

/// Whether entries exist beyond the loaded window before or after it.
bool moreBefore(Queue q) => q.start > 0;
bool moreAfter(Queue q) => q.start + q.entries.length < q.total;
