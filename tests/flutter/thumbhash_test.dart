import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_media/oriel_media.dart';
import 'package:oriel_silo/src/thumbhash.dart' as thumbhash;
import 'package:oriel_ui/src/widgets/image.dart';

// A valid landscape ThumbHash from Evan Wallace's reference samples.
const _sample = '1QcSHQRnh493V4dIh4eXh1h4kJUI';

void main() {
  test('ThumbHash corners match the four corner pixels of the decoded image', () {
    final full = thumbhash.decode(_sample)!;
    final c = thumbhash.corners(_sample)!;
    int at(int x, int y) {
      final i = (y * full.w + x) * 4;
      return (full.rgba[i] << 16) | (full.rgba[i + 1] << 8) | full.rgba[i + 2];
    }

    expect(c.topLeft, at(0, 0));
    expect(c.topRight, at(full.w - 1, 0));
    expect(c.bottomRight, at(full.w - 1, full.h - 1));
    expect(c.bottomLeft, at(0, full.h - 1));
  });

  testWidgets('RgbaImage decodes directly into a ui.Image through imageProvider', (tester) async {
    final source = thumbhash.blurImage(_sample)!;
    expect(source, isA<RgbaImage>());
    expect(source.rgba.length, source.width * source.height * 4);

    final image = await tester.runAsync(() async {
      final done = Completer<ui.Image>();
      final stream = imageProvider(source).resolve(ImageConfiguration.empty);
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) {
          done.complete(info.image);
          stream.removeListener(listener);
        },
        onError: (e, s) {
          done.completeError(e, s);
          stream.removeListener(listener);
        },
      );
      stream.addListener(listener);
      return done.future;
    });

    expect(image!.width, source.width);
    expect(image.height, source.height);
    image.dispose();
  });
}
