import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_jellyfin/oriel_jellyfin.dart' show jellyfinServer;
import 'package:oriel_jellyfin/src/api.dart' as jf_api;
import 'package:oriel_jellyfin/src/client.dart' as jf_client;
import 'package:oriel_jellyfin/src/provider.dart' as jf_provider;
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart' as media;
import 'package:oriel_plex/src/api.dart' as plex_api;
import 'package:oriel_plex/src/client.dart' as plex_client;
import 'package:oriel_silo/src/api.dart' as silo_api;
import 'package:oriel_silo/src/client.dart' as silo_client;
import 'package:oriel_silo/src/provider.dart' as silo_provider;
import 'package:oriel_ui/src/config.dart';
import 'package:oriel_ui/src/fonts.dart';
import 'package:oriel_ui/src/prefs.dart';
import 'package:oriel_ui/src/session.dart';
import 'package:oriel_ui/src/widgets/text.dart';

class _MemStore implements Store {
  _MemStore([Map<String, Object?> initial = const {}]) : data = Map<String, Object?>.of(initial);
  final Map<String, Object?> data;
  int saves = 0;

  @override
  Future<Map<String, Object?>> load() async => Map<String, Object?>.of(data);

  @override
  Future<void> save(Map<String, Object?> changes) async {
    saves++;
    for (final e in changes.entries) {
      if (e.value == null) {
        data.remove(e.key);
      } else {
        data[e.key] = e.value;
      }
    }
  }
}

class _DisposableAccount implements media.Account {
  int disposed = 0;

  @override
  bool get addsProfiles => false;

  @override
  media.AddressStep? get address => null;

  @override
  media.PasswordStep? get password => null;

  @override
  media.ServerProfilesStep? get serverProfiles => null;

  @override
  Future<bool> restore() async => false;

  @override
  Future<void> signIn(void Function(media.SignInCode) show, media.Cancel cancel) => cancel.whenCancelled;

  @override
  Future<void> signOut() async {}

  @override
  Future<List<media.Profile>> profiles() async => const [];

  @override
  String? lastProfile() => null;

  @override
  Future<media.Profile> useAccount() => throw UnimplementedError();

  @override
  Future<media.Profile?> resume(bool auto) async => null;

  @override
  Future<media.Profile> pick(media.Profile profile, [String? pin]) => throw UnimplementedError();

  @override
  Future<List<media.ServerChoice>> servers() async => const [];

  @override
  String? savedServer() => null;

  @override
  Future<void> saveServer(String id) async {}

  @override
  Future<media.Provider> connect(String id) => throw UnimplementedError();

  @override
  void dispose() {
    disposed++;
  }
}

void main() {
  group('AppConfig, Prefs, Fonts & Session ownership', () {
    test('defaultAppVersion is not stale 0.1.0 and configureApp swaps immutable config', () {
      expect(defaultAppVersion, isNot('0.1.0'));
      final prev = appConfig;
      addTearDown(() => configureApp(prev));

      const next = AppConfig(product: 'Dormer', serverKind: jellyfinServer, version: '0.8.0');
      configureApp(next);
      expect(appConfig, same(next));
      expect(appConfig.product, 'Dormer');
      expect(appConfig.version, '0.8.0');
      expect(appConfig.serverKind, jellyfinServer);
    });

    test('Prefs setters skip redundant notifications/saves and isolate state per instance', () async {
      final storeA = _MemStore();
      final storeB = _MemStore();
      final a = Prefs(settings: storeA);
      final b = Prefs(settings: storeB);
      addTearDown(() {
        a.dispose();
        b.dispose();
      });

      var notifications = 0;
      var spoilerBumps = 0;
      a.addListener(() => notifications++);
      a.spoilerVersion.addListener(() => spoilerBumps++);

      // Setting default values again must neither notify nor save.
      a.setQualityLocal(0);
      a.setQualityRemote(0);
      a.setAutoSignIn(false);
      a.setAutoSkipIntro(false);
      a.setSkipCredits(CreditsMode.manual);
      a.setUpNextWhen(UpNextWhen.finalCredits);
      a.setAutoPlay(true);
      a.setAutoPlayCountdown(10);
      a.setAccent(accents.first.id);
      a.setReduceMotion(false);
      a.setDebugLog(false);
      a.setHidesUnwatched('u1', false);
      expect(notifications, 0);
      expect(spoilerBumps, 0);
      expect(storeA.saves, 0);

      // Changing each value notifies and saves once; repeating the same value is a no-op.
      a.setQualityLocal(8000);
      a.setQualityLocal(8000);
      a.setAccent('teal');
      a.setAccent('teal');
      a.setReduceMotion(true);
      a.setReduceMotion(true);
      expect(notifications, 3);
      expect(storeA.saves, 3);

      a.setHidesUnwatched('u1', true);
      a.setHidesUnwatched('u1', true);
      expect(spoilerBumps, 1);
      expect(a.hidesUnwatched('u1'), isTrue);
      expect(b.hidesUnwatched('u1'), isFalse);

      a.saveLibraryState('u1/s1/lib', const LibraryState(view: LibraryView.collections));
      expect(a.libraryState('u1/s1/lib').view, LibraryView.collections);
      expect(b.libraryState('u1/s1/lib').view, LibraryView.library);
    });

    testWidgets('TextFonts listens to single extraFonts notifier for non-Latin text', (tester) async {
      final prev = extraFonts.value;
      extraFonts.value = const [];
      addTearDown(() => extraFonts.value = prev);

      var builds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TextFonts(
            child: Builder(builder: (context) {
              builds++;
              final style = TextFonts.resolve(context, '日本語', const TextStyle(fontFamily: 'Inter'));
              return Text(style?.fontFamilyFallback?.join(',') ?? 'none');
            }),
          ),
        ),
      );
      expect(builds, 1);
      expect(find.text('none'), findsOneWidget);

      extraFonts.value = const ['NotoJP'];
      await tester.pump();
      expect(builds, 2);
      expect(find.text('NotoJP'), findsOneWidget);
    });

    test('Session owns provider state and disposes previous and superseded accounts', () async {
      final prevStore = store;
      store = _MemStore({'clientId': 'c-session'});
      addTearDown(() => store = prevStore);

      final first = _DisposableAccount();
      final second = _DisposableAccount();
      final slowOpen = Completer<media.Account>();
      var calls = 0;

      final s = Session(openAccount: (_) {
        calls++;
        if (calls == 1) return Future.value(first);
        if (calls == 2) return slowOpen.future;
        return Future.value(second);
      });
      var sessionDisposed = false;
      addTearDown(() {
        if (!sessionDisposed) s.dispose();
      });

      expect(s.hasProvider, isFalse);
      expect(() => s.provider, throwsStateError);

      // Start #1 opens `first` and enters signIn.
      unawaited(s.start());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(first.disposed, 0);

      // Start #2 hangs in openAccount, then Start #3 supersedes it.
      final superseded = _DisposableAccount();
      unawaited(s.start());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      unawaited(s.start());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(first.disposed, 1);
      expect(second.disposed, 0);

      // Completing the superseded openAccount disposes that stale account immediately.
      slowOpen.complete(superseded);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(superseded.disposed, 1);

      s.dispose();
      sessionDisposed = true;
      expect(second.disposed, 1);
    });
  });

  group('Backend client, cache & TrackChoices isolation', () {
    late HttpOverrides? prevOverrides;
    setUp(() {
      prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
    });
    tearDown(() => HttpOverrides.global = prevOverrides);

    test('Plex ClientConfig sends per-instance User-Agent/identity and Server isolates ReplyCache', () async {
      final seenHeaders = <Map<String, String?>>[];
      var requests = 0;
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      http.listen((req) async {
        requests++;
        seenHeaders.add({
          'ua': req.headers.value(HttpHeaders.userAgentHeader),
          'product': req.headers.value('X-Plex-Product'),
          'version': req.headers.value('X-Plex-Version'),
          'clientId': req.headers.value('X-Plex-Client-Identifier'),
        });
        req.response.write(jsonEncode({'MediaContainer': {'Directory': []}}));
        await req.response.close();
      });

      final c1 = plex_client.ClientConfig(clientId: 'id-1', product: 'OrielA', version: '1.1.0');
      final c2 = plex_client.ClientConfig(clientId: 'id-2', product: 'OrielB', version: '2.2.0');
      addTearDown(() {
        c1.dispose(force: true);
        c2.dispose(force: true);
      });

      final base = 'http://127.0.0.1:${http.port}';
      final s1 = plex_client.Server('P1', 'srv', base, 'tok', true, client: c1);
      final s2 = plex_client.Server('P2', 'srv', base, 'tok', true, client: c2);

      await plex_api.sections(s1);
      await plex_api.sections(s1); // cached on s1
      await plex_api.sections(s2); // separate cache on s2 -> hits server again
      expect(requests, 2);
      expect(seenHeaders[0], {'ua': 'OrielA', 'product': 'OrielA', 'version': '1.1.0', 'clientId': 'id-1'});
      expect(seenHeaders[1], {'ua': 'OrielB', 'product': 'OrielB', 'version': '2.2.0', 'clientId': 'id-2'});
    });

    test('Jellyfin isolates ClientConfig, ReplyCache and TrackChoices per instance', () async {
      final seenHeaders = <Map<String, String?>>[];
      var detailRequests = 0;
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      http.listen((req) async {
        if (req.uri.path == '/Items/m1') {
          detailRequests++;
          seenHeaders.add({
            'ua': req.headers.value(HttpHeaders.userAgentHeader),
            'auth': req.headers.value('Authorization'),
          });
          req.response.write(jsonEncode({
            'Id': 'm1',
            'Type': 'Movie',
            'Name': 'Film',
            'MediaSources': [
              {
                'Id': 'v1',
                'DefaultAudioStreamIndex': 1,
                'MediaStreams': [
                  {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'Language': 'eng', 'IsDefault': true},
                  {'Type': 'Audio', 'Index': 2, 'Codec': 'ac3', 'Language': 'deu', 'IsDefault': false},
                ],
              },
            ],
          }));
        } else {
          req.response.write(jsonEncode({'Items': []}));
        }
        await req.response.close();
      });

      final c1 = jf_client.ClientConfig(deviceId: 'dev-1', product: 'DormerA', version: '1.0.0');
      final c2 = jf_client.ClientConfig(deviceId: 'dev-2', product: 'DormerB', version: '2.0.0');
      addTearDown(() {
        c1.dispose(force: true);
        c2.dispose(force: true);
      });

      final base = 'http://127.0.0.1:${http.port}';
      final s1 = jf_client.Server(base, 'srv', 'JF', 'u1', 'tok', client: c1);
      final s2 = jf_client.Server(base, 'srv', 'JF', 'u1', 'tok', client: c2);
      final p1 = jf_provider.JellyfinProvider(s1, (k, [v = const {}]) => k);
      final p2 = jf_provider.JellyfinProvider(s2, (k, [v = const {}]) => k);

      // Isolated ReplyCache: same server id & userId still fetches separately per Server instance.
      final item1 = (await p1.item('m1'))!;
      await jf_api.get(s1, '/Items/m1', {'Fields': jf_api.detail}); // cache hit on s1
      final item2Before = (await p2.item('m1'))!;
      expect(detailRequests, 2);
      expect(seenHeaders[0]['ua'], 'DormerA');
      expect(seenHeaders[0]['auth'], contains('Client="DormerA"'));
      expect(seenHeaders[0]['auth'], contains('DeviceId="dev-1"'));
      expect(seenHeaders[1]['ua'], 'DormerB');
      expect(seenHeaders[1]['auth'], contains('Client="DormerB"'));
      expect(seenHeaders[1]['auth'], contains('DeviceId="dev-2"'));

      // Isolated TrackChoices: saving audio track 3 (index 2 + 1) on p1 affects p1 only, not p2.
      final secondAudioId = item1.versions!.single.audio!.last.id;
      await p1.playback.saveTrack(item1, 0, media.TrackKind.audio, secondAudioId);
      final item1After = (await p1.item('m1'))!;
      final item2After = (await p2.item('m1'))!;
      expect(item1After.versions!.single.audio!.singleWhere((a) => a.selected).id, secondAudioId);
      expect(item2After.versions!.single.audio!.singleWhere((a) => a.selected).id, item2Before.versions!.single.audio!.first.id);
    });

    test('Silo isolates ClientConfig, ReplyCache and TrackChoices per instance', () async {
      final seenHeaders = <Map<String, String?>>[];
      var detailRequests = 0;
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      http.listen((req) async {
        if (req.uri.path == '/api/v2/catalog/items/m1') {
          detailRequests++;
          seenHeaders.add({
            'ua': req.headers.value(HttpHeaders.userAgentHeader),
            'deviceId': req.headers.value('X-Silo-Device-Id'),
            'deviceName': req.headers.value('X-Silo-Device-Name'),
          });
          req.response.write(jsonEncode({
            'content_id': 'm1',
            'type': 'movie',
            'title': 'Film',
            'versions': [
              {
                'file_id': 'f1',
                'audio_tracks': [
                  {'index': 0, 'codec': 'aac', 'language': 'eng', 'default': true},
                  {'index': 1, 'codec': 'ac3', 'language': 'jpn', 'default': false},
                ],
              },
            ],
          }));
        } else {
          req.response.write(jsonEncode({'versions': []}));
        }
        await req.response.close();
      });

      final c1 = silo_client.ClientConfig(deviceId: 'silo-1', product: 'CupolaA', version: '1.0.0');
      final c2 = silo_client.ClientConfig(deviceId: 'silo-2', product: 'CupolaB', version: '2.0.0');
      addTearDown(() {
        c1.dispose(force: true);
        c2.dispose(force: true);
      });

      final base = 'http://127.0.0.1:${http.port}';
      final l1 = silo_client.Login('acc1', 'ref1', (_) async {}, client: c1);
      final l2 = silo_client.Login('acc2', 'ref2', (_) async {}, client: c2);
      final s1 = silo_client.Server(base, 'srv', 'Silo', l1);
      final s2 = silo_client.Server(base, 'srv', 'Silo', l2);
      final p1 = silo_provider.SiloProvider(s1, (k, [v = const {}]) => k);
      final p2 = silo_provider.SiloProvider(s2, (k, [v = const {}]) => k);

      final item1 = (await p1.item('m1'))!;
      await silo_api.get(s1, '/catalog/items/m1', silo_api.widths); // cache hit on s1
      final item2Before = (await p2.item('m1'))!;
      expect(detailRequests, 2);
      expect(seenHeaders[0], {'ua': 'CupolaA', 'deviceId': 'silo-1', 'deviceName': 'CupolaA on Kodi'});
      expect(seenHeaders[1], {'ua': 'CupolaB', 'deviceId': 'silo-2', 'deviceName': 'CupolaB on Kodi'});

      final secondAudioId = item1.versions!.single.audio!.last.id;
      await p1.playback.saveTrack(item1, 0, media.TrackKind.audio, secondAudioId);
      final item1After = (await p1.item('m1'))!;
      final item2After = (await p2.item('m1'))!;
      expect(item1After.versions!.single.audio!.singleWhere((a) => a.selected).id, secondAudioId);
      expect(item2After.versions!.single.audio!.singleWhere((a) => a.selected).id, item2Before.versions!.single.audio!.first.id);
    });
  });
}
