import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';
import 'package:oriel_ui/src/i18n.dart';
import 'package:oriel_ui/src/nav.dart';
import 'package:oriel_ui/src/router.dart';
import 'package:oriel_ui/src/screens/details.dart';
import 'package:oriel_ui/src/theme.dart';
import 'package:oriel_ui/src/widgets/info.dart';

Widget _wrap(Widget child) => Directionality(
      textDirection: TextDirection.ltr,
      child: AppTheme(
        data: const AppThemeData(accent: Color(0xffebe6dc), reduceMotion: true),
        child: Overlay(initialEntries: [OverlayEntry(builder: (_) => Scope(name: 'main', child: child))]),
      ),
    );

void main() {
  group('AppRoute equality & tab deduplication', () {
    test('structural == and hashCode match identity fields across route types', () {
      expect(const HomeRoute(), equals(const HomeRoute()));
      expect(const HomeRoute().hashCode, const HomeRoute().hashCode);

      expect(
        const LibraryRoute('1', 'Movies', LibraryKind.movie),
        equals(const LibraryRoute('1', 'Movies', LibraryKind.movie)),
      );
      expect(
        const LibraryRoute('1', 'Movies', LibraryKind.movie).hashCode,
        const LibraryRoute('1', 'Movies', LibraryKind.movie).hashCode,
      );
      expect(
        const LibraryRoute('1', 'Movies', LibraryKind.movie),
        isNot(equals(const LibraryRoute('2', 'Shows', LibraryKind.show))),
      );

      expect(const SeasonRoute('s1', 'e1', 'ep1'), equals(const SeasonRoute('s1', 'e1', 'ep1')));
      expect(const SeasonRoute('s1', 'e1', 'ep1'), isNot(equals(const SeasonRoute('s1', 'e1', 'ep2'))));
      expect(const TitlesRoute('1', 'Action', person: 'p1'), equals(const TitlesRoute('1', 'Action', person: 'p1')));
      expect(const TitlesRoute('1', 'Action', person: 'p1'), isNot(equals(const TitlesRoute('1', 'Action', person: 'p2'))));
    });

    test('tab() keeps existing entry when switching to an equal root route', () {
      final prev = stack.value;
      addTearDown(() => stack.value = prev);

      tab(const LibraryRoute('1', 'Movies', LibraryKind.movie));
      final first = root();
      tab(const LibraryRoute('1', 'Movies', LibraryKind.movie));
      expect(identical(root(), first), isTrue);

      tab(const LibraryRoute('2', 'Shows', LibraryKind.show));
      expect(identical(root(), first), isFalse);
    });
  });

  group('LocalQueue & TileSheetThumbs', () {
    test('LocalQueue bounds stored orders with LRU eviction, shuffles copies, and clamps slice windows', () async {
      final queues = LocalQueue<String>(maxOrders: 3, window: 5);
      final loads = <String>[];
      Future<List<String>> load(String kind, String ref) async {
        loads.add('$kind:$ref');
        return ['$ref-1', '$ref-2', '$ref-3'];
      }

      await queues.order('show:s1', load);
      await queues.order('show:s2', load);
      await queues.order('show:s3', load);
      expect(queues.length, 3);

      // Touch show:s1 so show:s2 becomes least recently used.
      await queues.order('show:s1', load);
      expect(loads, ['show:s1', 'show:s2', 'show:s3']);

      // Adding a 4th order evicts show:s2.
      await queues.order('show:s4', load);
      expect(queues.length, 3);
      await queues.order('show:s1', load);
      expect(loads.length, 4); // s1 was still cached
      await queues.order('show:s2', load);
      expect(loads.length, 5); // s2 had been evicted and reloaded

      final shufId = await queues.shuffled('show:s1', load);
      expect(shufId.startsWith('shuffle:'), isTrue);
      final shufOrder = await queues.order(shufId, load);
      expect(shufOrder.shuffled, isTrue);
      expect(shufOrder.entries.toSet(), {'s1-1', 's1-2', 's1-3'});

      final bigOrder = (entries: List.generate(30, (i) => 'id$i'), shuffled: false);
      final endSlice = queues.slice(bigOrder, 29);
      expect(endSlice.start, 24);
      expect(endSlice.slice, ['id24', 'id25', 'id26', 'id27', 'id28', 'id29']);

      final pastSlice = queues.slice(bigOrder, 100);
      expect(pastSlice.start, 30);
      expect(pastSlice.slice, isEmpty);
    });

    test('TileSheetThumbs computes sheet & tile coordinates and rejects invalid inputs', () {
      final thumbs = TileSheetThumbs(
        columns: 2,
        rows: 2,
        width: 320,
        height: 180,
        count: 10,
        intervalMs: 10000,
        sheetUrl: (sheet) => 'http://example/sheet-$sheet.jpg',
        headers: const {'Authorization': 'Bearer tok'},
      );

      final f0 = thumbs.frameAt(0) as TileFrame;
      expect(f0.url, 'http://example/sheet-0.jpg');
      expect(f0.headers, const {'Authorization': 'Bearer tok'});
      expect(f0.tile, (column: 0, row: 0, columns: 2, width: 320, height: 180));

      final f3 = thumbs.frameAt(35) as TileFrame;
      expect(f3.url, 'http://example/sheet-0.jpg');
      expect(f3.tile, (column: 1, row: 1, columns: 2, width: 320, height: 180));

      final f4 = thumbs.frameAt(40) as TileFrame;
      expect(f4.url, 'http://example/sheet-1.jpg');
      expect(f4.tile, (column: 0, row: 0, columns: 2, width: 320, height: 180));

      // Negative clamps to 0; non-finite and zero dimensions return null.
      expect((thumbs.frameAt(-5) as TileFrame).tile, (column: 0, row: 0, columns: 2, width: 320, height: 180));
      expect(thumbs.frameAt(double.nan), isNull);
      expect(thumbs.frameAt(double.infinity), isNull);

      final bad = TileSheetThumbs(
        columns: 0,
        rows: 2,
        width: 320,
        height: 180,
        count: 4,
        intervalMs: 10000,
        sheetUrl: (sheet) => 'http://example/sheet-$sheet.jpg',
      );
      expect(bad.frameAt(5), isNull);
    });
  });

  group('Shared HTTP, JSON & convert helpers', () {
    HttpOverrides? prevOverrides;

    setUp(() {
      prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
    });

    tearDown(() {
      HttpOverrides.global = prevOverrides;
    });

    test('decodeServerJson throws Offline on malformed JSON and preserves valid payloads', () async {
      expect(await decodeServerJson('{"ok":true}'), {'ok': true});
      await expectLater(decodeServerJson('{not json', context: 'test'), throwsA(isA<Offline>()));
    });

    test('withQueryParams handles scalars, repeated lists, and skips nulls', () {
      final uri = withQueryParams('http://host:8096/Items', {
        'IncludeItemTypes': 'Movie',
        'Fields': ['Overview', 'Genres'],
        'Empty': null,
      });
      expect(uri.toString(), 'http://host:8096/Items?IncludeItemTypes=Movie&Fields=Overview&Fields=Genres');
    });

    test('sendHttp drains error response bodies and maps connection errors through onOffline', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var requests = 0;
      server.listen((req) async {
        requests++;
        req.response.statusCode = req.uri.path == '/err' ? 500 : 200;
        req.response.write(req.uri.path == '/err' ? 'x' * 4096 : 'ok');
        await req.response.close();
      });

      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final errRes = await sendHttp(
        client,
        'GET',
        Uri.parse('http://127.0.0.1:${server.port}/err'),
        onOffline: (m) => throw Offline(m),
      );
      expect(errRes.status, 500);
      expect(errRes.body, '');

      final okRes = await sendHttp(
        client,
        'GET',
        Uri.parse('http://127.0.0.1:${server.port}/ok'),
        onOffline: (m) => throw Offline(m),
      );
      expect(okRes.status, 200);
      expect(okRes.body, 'ok');
      expect(requests, 2);

      // Closed port maps SocketException via onOffline.
      final dead = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = dead.port;
      await dead.close(force: true);
      await expectLater(
        sendHttp(client, 'GET', Uri.parse('http://127.0.0.1:$deadPort/'), onOffline: (m) => throw Offline(m)),
        throwsA(isA<Offline>()),
      );
    });

    test('sendHttp sends form fields encoded', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        final body = await utf8.decoder.bind(req).join();
        req.response.write(jsonEncode({'type': req.headers.contentType?.mimeType, 'fields': Uri.splitQueryString(body)}));
        await req.response.close();
      });
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final res = await sendHttp(
        client,
        'POST',
        Uri.parse('http://127.0.0.1:${server.port}/'),
        form: {'pin': '12 34', 'name': 'a&b=ü'},
        onOffline: (m) => throw Offline(m),
      );
      expect(jsonDecode(res.body), {
        'type': 'application/x-www-form-urlencoded',
        'fields': {'pin': '12 34', 'name': 'a&b=ü'},
      });
    });

    test('sendHttp logs errors in debug mode and routine 200s only in dev mode', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        req.response.statusCode = req.uri.path == '/err' ? 500 : 200;
        req.response.write('ok');
        await req.response.close();
      });

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      addTearDown(() {
        debugLogging = false;
        devLogging = false;
      });

      Future<List<String>> capture(Future<void> Function() body) async {
        final lines = <String>[];
        await runZoned(
          body,
          zoneSpecification: ZoneSpecification(print: (_, _, _, line) => lines.add(line)),
        );
        return lines;
      }

      final okUrl = Uri.parse('http://127.0.0.1:${server.port}/ok');
      final errUrl = Uri.parse('http://127.0.0.1:${server.port}/err');

      // Default: no http lines at all.
      debugLogging = false;
      devLogging = false;
      final defaultLogs = await capture(() async {
        await sendHttp(client, 'GET', okUrl, onOffline: (m) => throw Offline(m));
        await sendHttp(client, 'GET', errUrl, onOffline: (m) => throw Offline(m));
      });
      expect(defaultLogs, isEmpty);

      // Settings Debug logging: errors logged, routine 200s omitted.
      debugLogging = true;
      devLogging = false;
      final debugLogs = await capture(() async {
        await sendHttp(client, 'GET', okUrl, onOffline: (m) => throw Offline(m));
        await sendHttp(client, 'GET', errUrl, onOffline: (m) => throw Offline(m));
      });
      expect(debugLogs.length, 1);
      expect(debugLogs.single, contains('http: GET /err -> 500'));

      // Dev logging: both 200s and errors logged.
      debugLogging = false;
      devLogging = true;
      final devLogs = await capture(() async {
        await sendHttp(client, 'GET', okUrl, onOffline: (m) => throw Offline(m));
        await sendHttp(client, 'GET', errUrl, onOffline: (m) => throw Offline(m));
      });
      expect(devLogs.length, 2);
      expect(devLogs.any((l) => l.contains('http: GET /ok -> 200')), isTrue);
      expect(devLogs.any((l) => l.contains('http: GET /err -> 500')), isTrue);
    });

    test('shared convert helpers normalize codecs, languages, audio formats and row types', () {
      expect(normalizeCodec('DTS'), 'dca');
      expect(normalizeCodec('HEVC'), 'hevc');
      expect(cleanLanguageTag('eng'), 'en');
      expect(cleanLanguageTag('und'), isNull);
      expect(cleanLanguageTag(''), isNull);
      expect(isAtmos('TrueHD 7.1 Atmos'), isTrue);
      expect(isDtsX('DTS:X Master Audio'), isTrue);
      expect(dtsHdOf('dca', 'dts-hd ma'), DtsHd.ma);
      expect(dtsHdOf('dca', 'dts-hd hra'), DtsHd.hra);

      expect(rowType([Item(id: '1', kind: Kind.movie, title: 'M')]), Kind.movie);
      expect(
        rowType([
          Item(id: '1', kind: Kind.movie, title: 'M'),
          Item(id: '2', kind: Kind.episode, title: 'E'),
        ]),
        isNull,
      );

      const msg = SessionMessage('Wrong password');
      expect('$msg', 'Wrong password');
    });
  });

  group('DetailMore & MetaLine', () {
    testWidgets('DetailMore opens Reader from menu and returns to menu on Back; opens directly with no options', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var closed = 0;
      await tester.pumpWidget(_wrap(DetailMore(
        title: 'Arrival',
        description: 'A linguist works with the military.',
        options: [DetailMoreOption(label: 'Mark watched', icon: 'check', onSelect: () {})],
        onClose: () => closed++,
      )));
      await tester.pump();
      expect(find.text('Arrival'), findsOneWidget);
      expect(find.text('Mark watched'), findsOneWidget);
      expect(find.text(t('action.description')), findsOneWidget);

      // First option is Full description (autofocused); select it to open Reader.
      nav.select();
      await tester.pump();
      expect(find.text('A linguist works with the military.'), findsOneWidget);

      // Back closes Reader and returns to More menu.
      nav.back();
      await tester.pump();
      expect(find.text('Mark watched'), findsOneWidget);
      expect(closed, 0);

      // Second Back closes DetailMore.
      nav.back();
      await tester.pump();
      expect(closed, 1);

      // With no extra options, DetailMore opens Reader directly and Back closes immediately.
      closed = 0;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_wrap(DetailMore(
        key: const ValueKey('direct'),
        title: 'Arrival',
        description: 'Direct summary.',
        options: const [],
        onClose: () => closed++,
      )));
      await tester.pump();
      expect(find.text('Direct summary.'), findsOneWidget);
      nav.back();
      await tester.pump();
      expect(closed, 1);
    });

    testWidgets('MetaLine renders typed String parts, accent, and trailing widget', (tester) async {
      await tester.pumpWidget(_wrap(const MetaLine(Meta(
        ['2016', '', '1h 56m', 'PG-13'],
        '8.2',
        Text('WATCHED'),
      ))));
      await tester.pump();
      final rich = tester.widget<Text>(find.byWidgetPredicate((w) => w is Text && w.textSpan != null));
      final plain = rich.textSpan!.toPlainText();
      expect(plain, contains('2016'));
      expect(plain, contains('1h 56m'));
      expect(plain, contains('PG-13'));
      expect(plain, contains('8.2'));
      expect(find.text('WATCHED'), findsOneWidget);
    });
  });
}
