import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_media/oriel_media.dart';
import 'package:oriel_ui/src/widgets/image.dart' as img;

LazyRgbaImage _solid(String key, int r, int g, int b) => LazyRgbaImage(
      key,
      () => (width: 2, height: 2, rgba: Uint8List.fromList([r, g, b, 255, r, g, b, 255, r, g, b, 255, r, g, b, 255])),
    );

void main() {
  testWidgets('preload releases its ImageInfo handle so evicted images can be freed', (tester) async {
    final source = _solid('preload-handle-test', 255, 0, 0);
    ImageInfo? ours;
    final (before, after) = await tester.runAsync(() async {
          final stream = img.imageProvider(source).resolve(ImageConfiguration.empty);
          final ready = Completer<ImageInfo>();
          late final ImageStreamListener listener;
          listener = ImageStreamListener((info, _) {
            ready.complete(info);
            scheduleMicrotask(() => stream.removeListener(listener));
          });
          stream.addListener(listener);
          ours = await ready.future;
          await Future<void>.delayed(Duration.zero);
          final before = ours!.image.debugGetOpenHandleStackTraces()!.length;

          await img.preload(source);
          await img.preload(source);
          await img.preload(source);
          await Future<void>.delayed(Duration.zero);
          final after = ours!.image.debugGetOpenHandleStackTraces()!.length;

          PaintingBinding.instance.imageCache.clear();
          PaintingBinding.instance.imageCache.clearLiveImages();
          return (before, after);
        }) ??
        (-1, -1);
    ours?.dispose();
    expect(after, before);
  });

  testWidgets('within does not leave a pending timer when the future completes early', (tester) async {
    final value = await img.within(Future.value(42), 5000);
    expect(value, 42);
  });

  test('within returns null on timeout or error without leaking unhandled errors', () async {
    final errors = <Object>[];
    int? timedOut = -1;
    int? failed = -1;
    await runZonedGuarded<Future<void>>(() async {
      final slow = Completer<int>();
      timedOut = await img.within(slow.future, 10);
      slow.completeError(StateError('too late'));
      failed = await img.within(Future<int>.error(StateError('early')), 50);
      await Future<void>.delayed(Duration.zero);
    }, (e, _) => errors.add(e));
    expect(timedOut, isNull);
    expect(failed, isNull);
    expect(errors, isEmpty);
  });

  testWidgets('RoundedNetImage clears the previous image when source changes to an uncached image', (tester) async {
    final first = _solid('swap-first', 255, 0, 0);
    final second = _solid('swap-second', 0, 255, 0);
    final third = _solid('swap-third', 0, 0, 255);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(width: 100, height: 100, child: img.RoundedNetImage(first, radius: 8)),
      ),
    );
    await tester.runAsync(() => img.preload(first));
    await tester.pump();
    expect(find.byType(CustomPaint), findsOneWidget);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(width: 100, height: 100, child: img.RoundedNetImage(second, radius: 8)),
      ),
    );
    // Before `second` finishes decoding asynchronously, `first` must not stay painted.
    expect(find.byType(CustomPaint), findsNothing);
    await tester.runAsync(() => img.preload(second));
    await tester.pump();
    expect(find.byType(CustomPaint), findsOneWidget);

    // A cached target still paints on the same frame without flashing empty.
    await tester.runAsync(() => img.preload(third));
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(width: 100, height: 100, child: img.RoundedNetImage(third, radius: 8)),
      ),
    );
    expect(find.byType(CustomPaint), findsOneWidget);
  });
}
