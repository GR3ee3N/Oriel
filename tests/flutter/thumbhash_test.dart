import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_jellyfin/src/blurhash.dart' as blurhash;
import 'package:oriel_jellyfin/src/convert.dart' as jf_convert;
import 'package:oriel_media/oriel_media.dart';
import 'package:oriel_silo/src/convert.dart' as silo_convert;
import 'package:oriel_silo/src/thumbhash.dart' as thumbhash;
import 'package:oriel_ui/src/widgets/image.dart';

// A valid landscape ThumbHash from Evan Wallace's reference samples.
const _sample = '1QcSHQRnh493V4dIh4eXh1h4kJUI';

// A standard 4x3 BlurHash from Wolt's reference samples.
const _blurSample = r'LEHV6nWB2yk8pyo0adR*.7kCMdnj';

Future<ui.Image> _resolve(ImageSource source) {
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
}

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

  testWidgets('blurImage decodes lazily through imageProvider and caches hits', (tester) async {
    final expected = thumbhash.decode(_sample)!;
    final source = thumbhash.blurImage(_sample)!;
    expect(source, isA<LazyRgbaImage>());

    final image = await tester.runAsync(() => _resolve(source));
    expect(image!.width, expected.w);
    expect(image.height, expected.h);
    image.dispose();

    // A LazyRgbaImage with the same key decodes only once across ImageCache hits.
    var decodes = 0;
    LazyRgbaImage make(String key) => LazyRgbaImage(key, () {
          decodes++;
          return (width: expected.w, height: expected.h, rgba: expected.rgba);
        });
    final a = make('lazy-hit-key');
    final b = make('lazy-hit-key');
    expect(a, equals(b));
    expect(decodes, 0);

    final img1 = await tester.runAsync(() => _resolve(a));
    final img2 = await tester.runAsync(() => _resolve(b));
    expect(decodes, 1);
    img1!.dispose();
    img2!.dispose();

    // An invalid ThumbHash reports an image error cleanly instead of crashing.
    final bad = thumbhash.blurImage('not-valid')!;
    final err = await tester.runAsync(() async {
      try {
        await _resolve(bad);
        return null;
      } catch (e) {
        return e;
      }
    });
    expect(err, isStateError);
  });

  test('LazyCorners defers computation until read and shares cache across Artwork.copyWith', () {
    var calls = 0;
    final art = Artwork(
      lazyColors: LazyCorners(() {
        calls++;
        return const Corners(1, 2, 3, 4);
      }),
    );
    final copied = art.copyWith(image: const ArtRef('/p'));
    expect(calls, 0);

    final c1 = copied.colors!;
    expect(calls, 1);
    expect(c1.topLeft, 1);
    expect(identical(art.colors, c1), isTrue);
    expect(calls, 1);

    // Silo and Jellyfin list conversions attach lazyColors without eager decode.
    final siloItem = silo_convert.item({
      'content_id': 'm1',
      'type': 'movie',
      'title': 'One',
      'backdrop_thumbhash': _sample,
    });
    expect(siloItem.art.lazyColors, isNotNull);
    final siloCorners = siloItem.art.colors!;
    final refThumb = thumbhash.corners(_sample)!;
    expect(siloCorners.topLeft, refThumb.topLeft);
    expect(siloCorners.bottomRight, refThumb.bottomRight);

    final jfItem = jf_convert.item({
      'Id': 'j1',
      'Type': 'Movie',
      'Name': 'One',
      'BackdropImageTags': ['t1'],
      'ImageBlurHashes': {
        'Backdrop': {'t1': _blurSample},
      },
    });
    expect(jfItem.art.lazyColors, isNotNull);
    final jfCorners = jfItem.art.colors!;
    final refBlur = blurhash.corners(_blurSample)!;
    expect(jfCorners.topLeft, refBlur.topLeft);
    expect(jfCorners.topRight, refBlur.topRight);
    expect(jfCorners.bottomRight, refBlur.bottomRight);
    expect(jfCorners.bottomLeft, refBlur.bottomLeft);
  });

  test('BlurHash corners decode accurately without allocations and reject invalid hashes', () {
    final c = blurhash.corners(_blurSample)!;
    expect(c.topLeft, 0x87a4b1);
    expect(c.topRight, 0x88a5b5);
    expect(c.bottomRight, 0x848e93);
    expect(c.bottomLeft, 0x889093);

    expect(blurhash.corners(null), isNull);
    expect(blurhash.corners('short'), isNull);
    expect(blurhash.corners('      '), isNull);
  });
}
