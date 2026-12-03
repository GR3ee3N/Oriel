import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_media/oriel_media.dart';

void main() {
  test('Cancel.wait stops immediately and cancels its timer', () async {
    final cancel = Cancel();
    final waiting = cancel.wait(const Duration(minutes: 1));
    cancel.cancel();
    await waiting;
    expect(cancel.cancelled, isTrue);
    await cancel.wait(const Duration(minutes: 1));
  });

  test('ReplyCache caps stored entries by oldest first', () async {
    final cache = ReplyCache();
    var loads = 0;
    for (var i = 0; i < ReplyCache.maxEntries + 1; i++) {
      await cache.cached('k$i', () async => ++loads);
    }
    expect(loads, ReplyCache.maxEntries + 1);
    // Newest entry is still cached; oldest was evicted.
    await cache.cached('k${ReplyCache.maxEntries}', () async => ++loads);
    expect(loads, ReplyCache.maxEntries + 1);
    await cache.cached('k0', () async => ++loads);
    expect(loads, ReplyCache.maxEntries + 2);
  });
}
