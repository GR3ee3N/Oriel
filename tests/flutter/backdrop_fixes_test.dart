import 'dart:async';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_media/oriel_media.dart' as media;
import 'package:oriel_ui/src/session.dart';
import 'package:oriel_ui/src/widgets/backdrop.dart';
import 'package:oriel_ui/src/widgets/hero.dart';

// 1x1 solid white PNG.
final _png1x1 = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xde, 0x00, 0x00, 0x00,
  0x0c, 0x49, 0x44, 0x41, 0x54, 0x08, 0xd7, 0x63, 0xf8, 0xff, 0xff, 0x3f,
  0x00, 0x05, 0xfe, 0x02, 0xfe, 0xdc, 0xcc, 0x59, 0xe7, 0x00, 0x00, 0x00,
  0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
];

class _StubProvider implements media.Provider {
  _StubProvider(this.baseUrl, this.onItem);
  final String baseUrl;
  final Future<media.Item?> Function(String id) onItem;

  @override
  media.ImageSource? image(media.ArtRef ref, int w, int h, {bool blur = false, bool logo = false}) =>
      media.UrlImage('$baseUrl${ref.path}');

  @override
  Future<media.Item?> item(String id) => onItem(id);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('$invocation');
}

void main() {
  test('Corners implements value equality and hashCode', () {
    final a = media.Corners(0x112233, 0x445566, 0x778899, 0xaabbcc);
    final b = media.Corners(0x112233, 0x445566, 0x778899, 0xaabbcc);
    final c = media.Corners(0x112233, 0x445566, 0x778899, 0x000000);
    expect(a, equals(b));
    expect(a.hashCode, equals(b.hashCode));
    expect(a, isNot(equals(c)));
  });

  testWidgets('Backdrop keeps outgoing scene at opacity 1.0 during fade and drops it when settled', (tester) async {
    const c1 = media.Corners(0x203040, 0x304050, 0x102030, 0x101820);
    const c2 = media.Corners(0x402030, 0x503040, 0x301020, 0x201018);
    final colors = ValueNotifier<media.Corners>(c1);

    await tester.runAsync(() => prepareBackdrop(null, c1));
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ValueListenableBuilder(
          valueListenable: colors,
          builder: (_, c, _) => Backdrop(colors: c),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    // Settled on c1: only 1 RawImage mounted at opacity 1.0.
    var images = tester.renderObjectList<RenderImage>(find.byType(RawImage)).toList();
    expect(images.length, 1);
    expect(images.single.opacity?.value ?? 1.0, 1.0);

    // Transition to c2: mid-fade has outgoing underneath at 1.0 and incoming on top in (0, 1).
    await tester.runAsync(() => prepareBackdrop(null, c2));
    colors.value = c2;
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    images = tester.renderObjectList<RenderImage>(find.byType(RawImage)).toList();
    expect(images.length, 2);
    expect(images[0].opacity?.value ?? 1.0, 1.0);
    expect(images[1].opacity?.value ?? 1.0, inExclusiveRange(0.0, 1.0));

    // Once fade finishes, outgoing scene is removed and only 1 RawImage remains.
    await tester.pumpAndSettle();
    images = tester.renderObjectList<RenderImage>(find.byType(RawImage)).toList();
    expect(images.length, 1);
    expect(images.single.opacity?.value ?? 1.0, 1.0);
  });

  testWidgets('prepareBackdrop does not cache failed fetches and HeroModel avoids double fetch when full supplies colors', (tester) async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevOverrides);

    var failCount = 0;
    var heroHits = 0;
    final server = await tester.runAsync(() async {
      final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      s.listen((req) async {
        if (req.uri.path == '/flaky.png') {
          failCount++;
          if (failCount == 1) {
            req.response.statusCode = 500;
          } else {
            req.response.add(_png1x1);
          }
        } else if (req.uri.path == '/hero-bg.png') {
          heroHits++;
          req.response.add(_png1x1);
        }
        await req.response.close();
      });
      return s;
    });
    addTearDown(() => tester.runAsync(() => server!.close(force: true)));

    const fullColors = media.Corners(0x102030, 0x203040, 0x304050, 0x405060);
    final stub = _StubProvider('http://127.0.0.1:${server!.port}', (id) async {
      return media.Item(
        id: id,
        kind: media.Kind.movie,
        title: 'Movie',
        art: const media.Artwork(backdrop: media.ArtRef('/hero-bg.png'), colors: fullColors),
      );
    });
    session.setProvider(stub);
    addTearDown(() => session.setProvider(null));

    // 1. Failed fetch must NOT poison _prepared: second prepareBackdrop retries HTTP.
    await tester.runAsync(() => prepareBackdrop(const media.ArtRef('/flaky.png'), null));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.runAsync(() => prepareBackdrop(const media.ArtRef('/flaky.png'), null));
    expect(failCount, 2);

    // 2. HeroModel with summary colors == null and full supplying colors fetches backdrop ONCE.
    final summary = media.Item(
      id: 'm1',
      kind: media.Kind.movie,
      title: 'Movie',
      art: const media.Artwork(backdrop: media.ArtRef('/hero-bg.png')),
    );
    final hero = HeroModel();
    addTearDown(hero.dispose);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ListenableBuilder(
          listenable: hero,
          builder: (_, _) => Backdrop(art: hero.art, colors: hero.colors),
        ),
      ),
    );

    await tester.runAsync(() async {
      final ready = Completer<void>();
      void onHero() {
        if (hero.value?.item.id == 'm1' && !ready.isCompleted) ready.complete();
      }
      hero.addListener(onHero);
      try {
        hero.show(summary);
        await ready.future.timeout(const Duration(seconds: 5));
      } finally {
        hero.removeListener(onHero);
      }
    });
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(hero.colors, equals(fullColors));
    expect(heroHits, 1);

    // 3. Season with null show does not throw synchronously in HeroModel.
    final orphanSeason = media.Item(id: 's1', kind: media.Kind.season, title: 'Season 1');
    await tester.runAsync(() async {
      final ready = Completer<void>();
      void onHero() {
        if (hero.value?.item.id == 's1' && !ready.isCompleted) ready.complete();
      }
      hero.addListener(onHero);
      try {
        hero.show(orphanSeason);
        await ready.future.timeout(const Duration(seconds: 5));
      } finally {
        hero.removeListener(onHero);
      }
    });
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  });
}
