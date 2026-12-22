import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_emby/src/client.dart' as emby_client;
import 'package:oriel_emby/src/playback.dart' as emby_playback;
import 'package:oriel_jellyfin/oriel_jellyfin.dart' show jellyfinAccount;
import 'package:oriel_jellyfin/src/api.dart' as jf_api;
import 'package:oriel_jellyfin/src/blurhash.dart' as jf_blurhash;
import 'package:oriel_jellyfin/src/client.dart' as jf_client;
import 'package:oriel_jellyfin/src/convert.dart' as jf_convert;
import 'package:oriel_jellyfin/src/playback.dart' as jf_playback;
import 'package:oriel_jellyfin/src/provider.dart' as jf_provider;
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';
import 'package:oriel_plex/src/api.dart' as plex_api;
import 'package:oriel_plex/src/client.dart' as plex_client;
import 'package:oriel_plex/src/convert.dart' as plex_convert;
import 'package:oriel_plex/src/discovery.dart' as plex_discovery;
import 'package:oriel_plex/src/watchlist.dart' as plex_watchlist;
import 'package:oriel_silo/oriel_silo.dart' show siloAccount;
import 'package:oriel_silo/src/catalog.dart' as silo_catalog;
import 'package:oriel_silo/src/client.dart' as silo_client;
import 'package:oriel_silo/src/playback.dart' as silo_playback;
import 'package:oriel_silo/src/provider.dart' as silo_provider;

class _MemStore implements Store {
  _MemStore([Map<String, Object?>? initial]) : data = Map<String, Object?>.of(initial ?? const {});
  Map<String, Object?> data;

  @override
  Future<Map<String, Object?>> load() async => Map<String, Object?>.of(data);

  @override
  Future<void> save(Map<String, Object?> changes) async {
    data = {...data, ...changes}..removeWhere((_, v) => v == null);
  }
}

void main() {
  for (final (open, failed) in [
    (jellyfinAccount, '/QuickConnect/Enabled'),
    (jellyfinAccount, '/QuickConnect/Initiate'),
    (siloAccount, '/api/v2/auth/device/start'),
  ]) {
    test('a 503 on $failed still lets Test sign in by password', () async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      var signedIn = false;
      http.listen((req) async {
        final r = req.response;
        if (req.uri.path == failed) {
          r.statusCode = 503;
        } else if (req.uri.path == '/QuickConnect/Enabled') {
          r.write('true');
        } else if (req.uri.path == '/Users/AuthenticateByName') {
          signedIn = true;
          r.write('{"User":{"Id":"u","Name":"Test"},"AccessToken":"tok"}');
        } else if (req.uri.path == '/api/v2/auth/login') {
          signedIn = true;
          r.write('{"access_token":"tok","refresh_token":"ref"}');
        } else {
          r.statusCode = 404;
        }
        await r.close();
      });
      final account = await open(
        clientId: 'cid', productName: 'App', appVersion: '1.0',
        text: (k, [v = const {}]) => k,
        settings: _MemStore({'server': {'address': 'http://127.0.0.1:${http.port}', 'id': 'srv', 'name': 'Home'}}),
        currentRun: () async => 'run',
      );
      final cancel = Cancel();
      SignInCode? shown;
      addTearDown(account.dispose);
      await account.signIn((c) {
        shown = c;
        cancel.cancel();
      }, cancel);
      expect(shown?.code, '');
      await account.password!.signIn('Test', 'pw');
      expect(signedIn, isTrue);
    });
  }

  final movie = Item(id: 'm', kind: Kind.movie, title: 'Movie', versions: const [
    Version(id: 'v', thumbs: false, file: FileRef('f', '/file')),
  ]);
  Future<MediaStream> seek(PlaybackBackend pb, int audio) => pb.stream(
    item: movie, version: 0, session: 'sess', at: audio * 10000, direct: false, quality: qualities.last, audio: audio, subtitle: 0,
  );
  Future<void> progress(PlaybackBackend pb) => pb.report(item: movie, session: 'sess', state: PlayState.playing, time: 31000, duration: 600000);

  for (final backend in ['Jellyfin', 'Emby', 'Silo']) {
    test('$backend reports the latest stream when an earlier request finishes last', () async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      final waiting = Completer<void>();
      final release = Completer<void>();
      final reports = <int>[];
      final closed = <String>[];
      var requests = 0;
      http.listen((req) async {
        final path = req.uri.path;
        final r = req.response;
        if (path.endsWith('/capabilities')) {
          r.write('{"installation_id":"app"}');
        } else if (path.endsWith('/PlaybackInfo') || path.endsWith('/start')) {
          final id = ++requests;
          if (id == 2) {
            waiting.complete();
            await release.future;
          }
          if (backend == 'Silo') {
            r.write('{"outcome":"playable","session_id":"$id","playback_plan":{"stream":{"url":"/play"}}}');
          } else {
            r.write('{"MediaSources":[{"Id":"v","TranscodingUrl":"/video?mode=convert"}]}');
          }
        } else {
          if (req.method == 'DELETE') {
            closed.add(path.split('/').last);
          } else if (path.endsWith('/progress')) {
            reports.add(int.parse(req.uri.pathSegments[3]));
          } else {
            final body = jsonDecode(await utf8.decodeStream(req)) as Map;
            reports.add((body['AudioStreamIndex'] as int) + 1);
          }
          r.write('{}');
        }
        await r.close();
      });
      final address = 'http://127.0.0.1:${http.port}';
      final PlaybackBackend pb = switch (backend) {
        'Jellyfin' => jf_playback.JellyfinPlayback(jf_client.Server(address, 'srv', 'Home', 'u', 'tok')),
        'Emby' => emby_playback.EmbyPlayback(emby_client.Server(address, 'srv', 'Home', 'u', 'tok')),
        _ => silo_playback.SiloPlayback(silo_client.Server(address, 'srv', 'Home', silo_client.Login('acc', 'ref', (_) async {}))),
      };
      await seek(pb, 1);
      final slow = seek(pb, 2);
      await waiting.future.timeout(const Duration(seconds: 2));
      await seek(pb, 3);
      release.complete();
      await slow;
      await progress(pb);
      expect(reports, [3]);
      if (backend == 'Silo') expect(closed, unorderedEquals(['1', '2']));
    });
  }

  test('Silo keeps reporting the playing session when a seek fails', () async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    final calls = <String>[];
    http.listen((req) async {
      final path = req.uri.path;
      if (path.endsWith('/capabilities')) {
        req.response.write('{"installation_id":"app"}');
      } else if (path.endsWith('/start') && calls.isNotEmpty) {
        req.response.statusCode = 503;
      } else {
        calls.add('${req.method} $path');
        req.response.write('{"outcome":"playable","session_id":"first","playback_plan":{"stream":{"url":"/play"}}}');
      }
      await req.response.close();
    });
    final pb = silo_playback.SiloPlayback(silo_client.Server('http://127.0.0.1:${http.port}', 'srv', 'Home', silo_client.Login('acc', 'ref', (_) async {})));
    await seek(pb, 1);
    await expectLater(seek(pb, 2), throwsA(isA<ServerError>()));
    await progress(pb);
    expect(calls, ['POST /api/v2/playback/start', 'POST /api/v2/playback/first/progress']);
  });

  group('oriel_media & oriel_kodi shared helpers', () {
    test('ReplyCache promotes hits (true LRU)', () async {
      final cache = ReplyCache();
      var loads = 0;
      for (var i = 0; i < ReplyCache.maxEntries; i++) {
        await cache.cached('k$i', () async => ++loads);
      }
      // Access k0 so it becomes most recently used; k1 is now least recently used.
      await cache.cached('k0', () async => ++loads);
      expect(loads, ReplyCache.maxEntries);

      // Adding one more entry should evict k1, NOT k0.
      await cache.cached('k-new', () async => ++loads);
      expect(loads, ReplyCache.maxEntries + 1);

      await cache.cached('k0', () async => ++loads);
      expect(loads, ReplyCache.maxEntries + 1);
      await cache.cached('k1', () async => ++loads);
      expect(loads, ReplyCache.maxEntries + 2);
    });

    test('UrlImage equality and cacheKey distinguish different headers without exposing tokens', () {
      const a = UrlImage('https://srv/img.jpg', headers: {'X-Plex-Token': 'secret-a'});
      const b = UrlImage('https://srv/img.jpg', headers: {'X-Plex-Token': 'secret-b'});
      const a2 = UrlImage('https://srv/img.jpg', headers: {'X-Plex-Token': 'secret-a'});
      expect(a, equals(a2));
      expect(a.hashCode, equals(a2.hashCode));
      expect(a, isNot(equals(b)));
      expect(a.cacheKey, isNot(equals(b.cacheKey)));
      expect(a.cacheKey, isNot(contains('secret-a')));
      const blurred = UrlImage('https://srv/img.jpg', headers: {'X-Plex-Token': 'secret-a'}, blur: true);
      expect(a, isNot(equals(blurred)));
      expect(a.cacheKey, isNot(equals(blurred.cacheKey)));
    });

    test('isLocalHost and addressCandidates handle IPv6 loopback, link-local, ULA & bare literals', () {
      expect(isLocalHost('::1'), isTrue);
      expect(isLocalHost('[::1]'), isTrue);
      expect(isLocalHost('fe80::1'), isTrue);
      expect(isLocalHost('[fe80::1%eth0]'), isTrue);
      expect(isLocalHost('fd12:3456::1'), isTrue);
      expect(isLocalHost('169.254.1.10'), isTrue);
      expect(isLocalHost('fc.example.com'), isFalse);

      expect(addressCandidates('::1', 8096), ['https://[::1]', 'http://[::1]:8096', 'http://[::1]']);
      expect(addressCandidates('fd00::1234', 8096), ['https://[fd00::1234]', 'http://[fd00::1234]:8096', 'http://[fd00::1234]']);
      expect(addressCandidates('[::1]:8096', 8096), ['http://[::1]:8096', 'https://[::1]:8096']);
    });

    test('runHttp aborts an in-flight request when cancel completes', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final arrived = Completer<void>();
      final release = Completer<void>();
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        await server.close(force: true);
      });
      server.listen((req) async {
        if (!arrived.isCompleted) arrived.complete();
        await release.future;
        try {
          req.response.write('late');
          await req.response.close();
        } catch (_) {}
      });

      final client = newHttpClient();
      addTearDown(() => client.close(force: true));
      final cancel = Cancel();
      final future = runHttp(
        client,
        'GET',
        Uri.parse('http://127.0.0.1:${server.port}/hang'),
        const Duration(seconds: 10),
        (req) async {
          final r = await req.close();
          return r.transform(utf8.decoder).join();
        },
        cancel: cancel.whenCancelled,
      );
      await arrived.future;
      cancel.cancel();
      await expectLater(future, throwsA(isA<HttpCancelledException>()));
    });
  });

  group('Jellyfin backend fixes', () {
    test('blurhash rejects invalid base83 characters and convert normalizes dts/dca to dca', () {
      expect(jf_blurhash.corners('      '), isNull);
      expect(jf_blurhash.corners('!invalid!hash!'), isNull);

      for (final rawCodec in ['dca', 'dts']) {
        final item = jf_convert.item({
          'Id': 'm1',
          'Type': 'Movie',
          'Name': 'Test',
          'MediaSources': [
            {
              'Id': 's1',
              'MediaStreams': [
                {'Type': 'Audio', 'Index': 1, 'Codec': rawCodec, 'Profile': 'DTS-HD MA', 'Channels': 6},
              ],
            },
          ],
        });
        final audio = item.versions!.single.audio!.single;
        expect(audio.codec, 'dca');
        expect(audio.dtsHd, DtsHd.ma);
        expect(audio.format, 'DTS 5.1');
      }
    });

    test('Jellyfin playback handles subpath TranscodingUrl, out-of-range queue window, bad trickplay, item errors & ensureWatched invalidation', () async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      var metaFetches = 0;

      http.listen((req) async {
        final r = req.response;
        if (req.uri.path == '/jf/Items/m1/PlaybackInfo') {
          r.write(jsonEncode({
            'MediaSources': [
              {'Id': 'v1', 'TranscodingUrl': '/jf/videos/m1/main.mkv?ApiKey=secret&TranscodeReasons=VideoCodecNotSupported'},
            ],
          }));
        } else if (req.uri.path == '/jf/Items/m1' && req.uri.queryParameters['Fields'] == 'Trickplay') {
          r.write(jsonEncode({
            'Trickplay': {
              'v1': {
                '320': {'Width': 320, 'Height': 180, 'TileWidth': 0, 'TileHeight': 5, 'ThumbnailCount': 10, 'Interval': 10000},
              },
            },
          }));
        } else if (req.uri.path == '/jf/Items/m1' && req.uri.queryParameters['Fields'] == 'Id') {
          r.write(jsonEncode({'Id': 'm1', 'UserData': {'Played': false}}));
        } else if (req.uri.path == '/jf/Items/m1') {
          metaFetches++;
          r.write(jsonEncode({'Id': 'm1', 'Type': 'Movie', 'Name': 'M'}));
        } else if (req.uri.path == '/jf/UserPlayedItems/m1' && req.method == 'POST') {
          r.write('{}');
        } else if (req.uri.path == '/jf/Items/err500') {
          r.statusCode = 500;
        } else if (req.uri.path == '/jf/Items/missing404') {
          r.statusCode = 404;
        } else {
          r.write(jsonEncode({'Items': []}));
        }
        await r.close();
      });

      final server = jf_client.Server('http://127.0.0.1:${http.port}/jf', 's1', 'JF', 'u1', 'tok');
      final pb = jf_playback.JellyfinPlayback(server);
      final movie = Item(
        id: 'm1',
        kind: Kind.movie,
        title: 'M',
        versions: const [Version(id: 'v1', thumbs: true, file: FileRef('v1', '/Videos/m1/stream'))],
      );

      final stream = await pb.stream(
        item: movie,
        version: 0,
        session: 'sess1',
        at: 10000,
        direct: false,
        quality: qualities.last,
        audio: 0,
        subtitle: 0,
      );
      expect(stream.path, startsWith('/videos/m1/main.mkv?'));
      expect(stream.path, isNot(startsWith('/jf/')));

      expect(await pb.thumbs(movie, 0), isNull);

      await expectLater(pb.around('badid'), throwsStateError);
      final q = await pb.around('item:m1', '999');
      expect(q.entries, isEmpty);

      final prov = jf_provider.JellyfinProvider(server, (k, [v = const {}]) => k);
      expect(await prov.item('missing404'), isNull);
      await expectLater(prov.item('err500'), throwsA(isA<ServerError>()));

      // ensureWatched invalidates cached item details.
      await prov.item('m1');
      expect(metaFetches, 1);
      await prov.item('m1');
      expect(metaFetches, 1);
      expect(await pb.ensureWatched(movie), isTrue);
      await prov.item('m1');
      expect(metaFetches, 2);
    });

    test('Jellyfin letters() caches as one composite entry without evicting other cached replies', () async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      var letterRequests = 0;
      var otherRequests = 0;

      http.listen((req) async {
        final r = req.response;
        if (req.uri.path == '/UserViews') {
          r.write(jsonEncode({'Items': [{'Id': 'lib1', 'Name': 'Movies', 'CollectionType': 'movies'}]}));
        } else if (req.uri.path == '/Items' && req.uri.queryParameters['Limit'] == '1') {
          letterRequests++;
          r.write(jsonEncode({'TotalRecordCount': req.uri.queryParameters['NameStartsWith'] == 'A' ? 3 : 0}));
        } else if (req.uri.path.startsWith('/Items/probe')) {
          otherRequests++;
          r.write(jsonEncode({'Id': req.uri.path.split('/').last, 'Type': 'Movie', 'Name': 'P'}));
        } else {
          r.write(jsonEncode({'Items': []}));
        }
        await r.close();
      });

      final server = jf_client.Server('http://127.0.0.1:${http.port}', 's-letters', 'JF', 'u1', 'tok');
      final prov = jf_provider.JellyfinProvider(server, (k, [v = const {}]) => k);

      // Fill 50 cache entries (out of 64).
      for (var i = 0; i < 50; i++) {
        await jf_api.get(server, '/Items/probe$i');
      }
      expect(otherRequests, 50);

      // Calling letters() makes 27 server calls, but occupies only 1 ReplyCache slot
      // (plus 1 for /UserViews = 52 <= 64, so probe0 must NOT be evicted!).
      final res1 = await prov.letters('lib1', const TitleQuery());
      expect(res1, [(key: 'A', size: 3)]);
      expect(letterRequests, 27);

      // Second letters() call hits the composite cache entry (0 new requests).
      final res2 = await prov.letters('lib1', const TitleQuery());
      expect(res2, [(key: 'A', size: 3)]);
      expect(letterRequests, 27);

      // probe0 is still cached because letters() did not consume 27 cache slots.
      await jf_api.get(server, '/Items/probe0');
      expect(otherRequests, 50);
    });

    test('Jellyfin account computes avatar URL from current server address and updates saved user on pick/signOut', () async {
      final mem = _MemStore({
        'server': {'address': 'http://10.0.0.1:8096', 'id': 'srv1', 'name': 'OldJF'},
        'users': [
          {'id': 'u1', 'name': 'Test', 'token': 'tok1', 'photo': 'http://10.0.0.1:8096/Users/u1/Images/Primary?tag=abc&maxHeight=240'},
          {'id': 'u2', 'name': 'Other', 'token': 'tok2', 'photoTag': 'xyz'},
        ],
        'userId': 'u1',
      });

      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      http.listen((req) async {
        final r = req.response;
        if (req.uri.path == '/System/Info/Public') {
          r.write(jsonEncode({'Id': 'srv1', 'ServerName': 'NewJF'}));
        } else if (req.uri.path == '/Users/Me' || req.uri.path == '/Sessions/Logout') {
          r.write('{}');
        }
        await r.close();
      });

      final acct = await jellyfinAccount(
        clientId: 'cid',
        productName: 'Dormer',
        appVersion: '1.0',
        text: (k, [v = const {}]) => k,
        settings: mem,
        currentRun: () async => 'run1',
      );
      final newAddr = 'http://127.0.0.1:${http.port}';
      await acct.address!.set(newAddr);

      final profiles = await acct.profiles();
      expect(profiles.first.photo, '$newAddr/Users/u1/Images/Primary?tag=abc&maxHeight=240');
      expect(profiles.last.photo, '$newAddr/Users/u2/Images/Primary?tag=xyz&maxHeight=240');

      await acct.pick(profiles.last);
      expect(acct.lastProfile(), 'u2');
      await acct.signOut();
      expect(acct.lastProfile(), isNull);
    });
  });

  group('Plex backend fixes', () {
    test('filterId preserves = in values and filterValues survives literal %', () async {
      final converted = plex_convert.item({
        'ratingKey': '1',
        'type': 'movie',
        'title': 'T',
        'Collection': [
          {'tag': 'Test', 'filter': 'collection=a=b=c'},
        ],
      });
      expect(converted.collections!.single.id, 'a=b=c');

      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      http.listen((req) async {
        req.response.write(jsonEncode({
          'MediaContainer': {
            'Directory': [
              {'key': '100%', 'title': '100%'},
              {'key': 'de%2F12', 'title': 'FSK 12'},
            ],
          },
        }));
        await req.response.close();
      });
      final srv = plex_client.Server('Plex', 'p1', 'http://127.0.0.1:${http.port}', 'tok', true);
      final choices = await plex_api.filterValues(srv, '1', 'contentRating');
      expect(choices.map((c) => c.key).toList(), ['100%', 'de/12']);
    });

    test('PlexWatchlist failed stale request does not clear a newer cached fetch', () async {
      var call = 0;
      final failFirst = Completer<void>();
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        if (!failFirst.isCompleted) failFirst.complete();
        await http.close(force: true);
      });
      http.listen((req) async {
        call++;
        if (call == 1) {
          await failFirst.future;
          req.response.statusCode = 500;
          await req.response.close();
        } else {
          req.response.write(jsonEncode({
            'MediaContainer': {
              'totalSize': 1,
              'Metadata': [
                {'ratingKey': '1', 'type': 'movie', 'title': 'M', 'guid': 'plex://movie/1'},
              ],
            },
          }));
          await req.response.close();
        }
      });

      final base = 'http://127.0.0.1:${http.port}';
      final srv = plex_client.Server('Plex', 'p1', base, 'tok', true);
      final wl = plex_watchlist.PlexWatchlist(srv, () => 'tok', base: base);

      final first = wl.items();
      // Forget before first finishes, then start a second successful fetch.
      wl.forget();
      final second = await wl.items();
      expect(second.length, 1);

      // Now let the stale first request fail.
      failFirst.complete();
      await expectLater(first, throwsA(isA<ServerError>()));

      // The newer cached fetch must still be cached (call count stays 2).
      final third = await wl.items();
      expect(third.length, 1);
      expect(call, 2);
    });

    test('Plex probes anonymously and aborts slower connections once a higher-priority address wins', () async {
      final fast = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final slow = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final slowArrived = Completer<void>();
      final slowClosed = Completer<void>();
      final openSockets = <Socket>[];
      addTearDown(() async {
        for (final s in openSockets) {
          s.destroy();
        }
        await fast.close(force: true);
        await slow.close();
      });

      slow.listen((socket) {
        openSockets.add(socket);
        socket.listen(
          (_) {
            if (!slowArrived.isCompleted) slowArrived.complete();
          },
          onDone: () {
            if (!slowClosed.isCompleted) slowClosed.complete();
          },
          onError: (_) {
            if (!slowClosed.isCompleted) slowClosed.complete();
          },
        );
      });

      String? probeToken;
      fast.listen((req) async {
        probeToken = req.headers.value('X-Plex-Token');
        await slowArrived.future;
        req.response.write(jsonEncode({'MediaContainer': {'machineIdentifier': 'mid-1'}}));
        await req.response.close();
      });

      final resource = plex_discovery.Resource.fromJson({
        'name': 'MyPlex',
        'clientIdentifier': 'mid-1',
        'provides': 'server',
        'owned': true,
        'httpsRequired': false,
        'connections': [
          {'uri': 'http://127.0.0.1:${fast.port}', 'address': '127.0.0.1', 'port': fast.port, 'local': true},
          {'uri': 'http://127.0.0.1:${slow.port}', 'address': '127.0.0.1', 'port': slow.port, 'local': false, 'relay': true},
        ],
      });

      final client = plex_client.ClientConfig();
      addTearDown(() => client.dispose(force: true));
      final connected = await plex_discovery.connect(client, resource, 'tok');
      expect(connected.uri, 'http://127.0.0.1:${fast.port}');
      expect(connected.token, 'tok');
      expect(probeToken, isNull);
      // The slow relay probe's TCP socket should close promptly instead of hanging for 10s.
      await slowClosed.future.timeout(const Duration(seconds: 2));
    });
  });

  group('Silo backend fixes', () {
    test('catalog browse stops on empty page, provider passes widths on collections/related, rethrows non-404 item errors, & ensureWatched invalidates cache', () async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      var queryCalls = 0;
      var detailCalls = 0;
      final widthsSeen = <String, bool>{};

      http.listen((req) async {
        final r = req.response;
        if (req.uri.path == '/api/v2/catalog/query') {
          queryCalls++;
          r.write(jsonEncode({
            'total': 10,
            'items': queryCalls == 1 ? [{'content_id': 'i1', 'type': 'movie', 'title': 'One'}] : [],
            'page': {'has_more': true, 'next_cursor': 'c1'},
          }));
        } else if (req.uri.path == '/api/v2/library/lib1/collections') {
          widthsSeen['collections'] = req.uri.queryParameters.containsKey('poster_width');
          r.write(jsonEncode({'collections': []}));
        } else if (req.uri.path == '/api/v2/recommendations/similar/i1') {
          widthsSeen['related'] = req.uri.queryParameters.containsKey('poster_width');
          r.write(jsonEncode({'items': []}));
        } else if (req.uri.path == '/api/v2/catalog/items/i1') {
          if (req.uri.queryParameters.containsKey('poster_width')) detailCalls++;
          r.write(jsonEncode({'content_id': 'i1', 'type': 'movie', 'title': 'One', 'user_state': {'played': false}}));
        } else if (req.uri.path == '/api/v2/watched/i1' && req.method == 'POST') {
          r.write('{}');
        } else if (req.uri.path == '/api/v2/catalog/items/err500') {
          r.statusCode = 500;
        } else if (req.uri.path == '/api/v2/catalog/items/missing404') {
          r.statusCode = 404;
        } else if (req.uri.path == '/api/v2/watch/i1/trickplay') {
          r.write(jsonEncode({
            'thumbnail_count': 10,
            'interval_ms': 10000,
            'tile_columns': 0,
            'tile_rows': 5,
            'thumbnail_width': 320,
            'thumbnail_height': 180,
            'sheets': [{'index': 0, 'url': '/s0.jpg'}],
          }));
        } else {
          r.write('{}');
        }
        await r.close();
      });

      final login = silo_client.Login('acc', 'ref', (_) async {});
      final srv = silo_client.Server('http://127.0.0.1:${http.port}', 'silo1', 'Silo', login);
      final page = await silo_catalog.browse(srv, {'source': 'query'}, 0, 50);
      expect(queryCalls, 2);
      expect(page.items.length, 1);

      final prov = silo_provider.SiloProvider(srv, (k, [v = const {}]) => k);
      await prov.collections('lib1');
      await prov.related('i1');
      expect(widthsSeen['collections'], isTrue);
      expect(widthsSeen['related'], isTrue);

      expect(await prov.item('missing404'), isNull);
      await expectLater(prov.item('err500'), throwsA(isA<ServerError>()));

      // Trickplay with tile_columns == 0 returns null instead of dividing by zero.
      final pb = silo_playback.SiloPlayback(srv);
      final movie = Item(
        id: 'i1',
        kind: Kind.movie,
        title: 'One',
        versions: const [Version(id: 'f1', thumbs: true, file: FileRef('f1', '/f1'))],
      );
      expect(await pb.thumbs(movie, 0), isNull);

      // ensureWatched invalidates cached item details.
      await prov.item('i1');
      expect(detailCalls, 1);
      await prov.item('i1');
      expect(detailCalls, 1);
      expect(await pb.ensureWatched(movie), isTrue);
      await prov.item('i1');
      expect(detailCalls, 2);
    });

    test('Silo signIn cancels device code on user cancel and tolerates transient poll 503', () async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      var pollCount = 0;
      String? cancelledCode;
      final sawSecondPoll = Completer<void>();

      http.listen((req) async {
        final r = req.response;
        if (req.uri.path == '/api/v2/auth/device/start') {
          r.write(jsonEncode({
            'device_code': 'dc-42',
            'user_code': '12345678',
            'verification_uri': 'https://silo/activate',
            'expires_in': 300,
            'interval': 1,
          }));
        } else if (req.uri.path == '/api/v2/auth/device/poll') {
          pollCount++;
          if (pollCount == 1) {
            r.statusCode = 503;
          } else {
            if (!sawSecondPoll.isCompleted) sawSecondPoll.complete();
            r.write(jsonEncode({'status': 'pending', 'poll_after': 1}));
          }
        } else if (req.uri.path == '/api/v2/auth/device/cancel') {
          final body = jsonDecode(await utf8.decodeStream(req)) as Map;
          cancelledCode = body['device_code'] as String?;
          r.write('{}');
        } else {
          r.write('{}');
        }
        await r.close();
      });

      final mem = _MemStore({
        'server': {'address': 'http://127.0.0.1:${http.port}', 'id': 'silo1', 'name': 'Silo'},
      });
      final acct = await siloAccount(
        clientId: 'cid',
        productName: 'Cupola',
        appVersion: '1.0',
        text: (k, [v = const {}]) => k,
        settings: mem,
        currentRun: () async => 'run1',
      );

      final cancel = Cancel();
      final codes = <String>[];
      final signingIn = acct.signIn((c) => codes.add(c.code), cancel);

      // Wait until the poll loop survived the 503 and performed a second poll.
      await sawSecondPoll.future.timeout(const Duration(seconds: 5));
      cancel.cancel();
      await signingIn;

      expect(codes, ['1234 5678']);
      expect(cancelledCode, 'dc-42');
    });
  });
}
