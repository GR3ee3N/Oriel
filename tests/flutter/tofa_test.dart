import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart' as media;
import 'package:oriel_tofa/oriel_tofa.dart';
import 'package:oriel_tofa/src/api.dart' as api;
import 'package:oriel_tofa/src/client.dart' as tofa_client;
import 'package:oriel_tofa/src/convert.dart' as tofa_convert;
import 'package:oriel_tofa/src/discovery.dart' as discovery;
import 'package:oriel_tofa/src/provider.dart' as tofa_provider;
import 'package:oriel_ui/src/config.dart';
import 'package:oriel_ui/src/i18n.dart';
import 'package:oriel_ui/src/session.dart';

class _MemStore implements Store {
  _MemStore([Map<String, Object?> initial = const {}]) : data = Map<String, Object?>.of(initial);
  final Map<String, Object?> data;

  @override
  Future<Map<String, Object?>> load() async => Map<String, Object?>.of(data);

  @override
  Future<void> save(Map<String, Object?> changes) async {
    for (final e in changes.entries) {
      if (e.value == null) {
        data.remove(e.key);
      } else {
        data[e.key] = e.value;
      }
    }
  }
}

void main() {
  late HttpOverrides? prevOverrides;
  setUp(() {
    prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDown(() => HttpOverrides.global = prevOverrides);

  test('discovery checks server identity without credentials', () async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    final base = 'http://127.0.0.1:${http.port}';
    final probes = <String?>[];
    http.listen((req) async {
      if (req.uri.path == '/api/v1/auth/status') {
        probes.add(req.headers.value('Authorization'));
        req.response.write(jsonEncode({'server_id': 'other'}));
      } else {
        req.response.write(jsonEncode({
          'candidates': [{'type': 'lan-direct', 'url': base}],
        }));
      }
      await req.response.close();
    });
    final client = tofa_client.ClientConfig(cloudUrl: base);
    addTearDown(() => client.dispose(force: true));
    final cloud = tofa_client.CloudSession('cloud', 'refresh', (_) async {}, client: client);
    final server = tofa_client.ServerSession('one', 'access', 'refresh', cloud, (_) async {});
    final entry = discovery.ServerEntry.fromJson({'id': 'one'});
    await expectLater(discovery.connect(cloud, entry, server), throwsA(isA<media.Unreachable>()));
    expect(probes, [null]);
  });

  test('only artwork on the server origin gets credentials', () {
    final cloud = tofa_client.CloudSession('cloud', 'refresh', (_) async {});
    final session = tofa_client.ServerSession('one', 'access', 'refresh', cloud, (_) async {});
    final server = tofa_client.Server('https://media.example.com', 'one', 'Home', session, local: true, profileToken: 'profile');
    Map<String, String>? headers(String path) => (api.imageSource(server, media.ArtRef(path), 100, 100) as media.UrlImage).headers;
    expect(headers('/cache/cover')?['X-Profile-Token'], 'profile');
    expect(headers('https://media.example.com:8443/cover'), isNull);
    expect(headers('http://media.example.com/cover'), isNull);
    expect(headers('//other.example.com/cover'), isNull);
  });

  group('Tofa account & ServerProfilesStep flow', () {
    test('signs in via cloud device flow, selects server before profiles, unlocks PIN and switches servers', () async {
      final prevStore = store;
      final prevConfig = appConfig;
      final mem = _MemStore({'clientId': 'c-tofa-1'});
      store = mem;
      configureApp(const AppConfig(product: 'Lucarne', serverKind: tofaServer));
      addTearDown(() {
        store = prevStore;
        configureApp(prevConfig);
      });

      var devicePolls = 0;
      String? lastVerifiedPin;
      final mediaServerA = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final mediaServerB = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final cloudServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await mediaServerA.close(force: true);
        await mediaServerB.close(force: true);
        await cloudServer.close(force: true);
      });

      final urlA = 'http://127.0.0.1:${mediaServerA.port}';
      final urlB = 'http://127.0.0.1:${mediaServerB.port}';
      final cloudUrl = 'http://127.0.0.1:${cloudServer.port}';

      cloudServer.listen((req) async {
        final path = req.uri.path;
        if (req.method == 'POST' && path == '/device/code') {
          req.response.write(jsonEncode({
            'device_code': 'dev-code-1',
            'user_code': 'ABCD-EFGH',
            'verification_uri': 'https://app.tofa.tv/link',
            'verification_uri_complete': 'https://app.tofa.tv/link?code=ABCDEFGH',
            'expires_in': 600,
            'interval': 1,
          }));
        } else if (req.method == 'POST' && path == '/device/token') {
          devicePolls++;
          if (devicePolls == 1) {
            req.response.statusCode = 400;
            req.response.write(jsonEncode({'error': 'authorization_pending'}));
          } else {
            req.response.write(jsonEncode({
              'access_token': 'cloud-acc-1',
              'refresh_token': 'cloud-ref-1',
              'token_type': 'Bearer',
              'expires_in': 900,
            }));
          }
        } else if (req.method == 'GET' && path == '/v1/me') {
          req.response.write(jsonEncode({'identity_id': 'id-1', 'email': 'test@example.com', 'tier': 'free', 'email_verified': true, 'is_staff': false, 'founding_tester': false}));
        } else if (req.method == 'GET' && path == '/servers') {
          req.response.write(jsonEncode({
            'items': [
              {'id': 'srv-a', 'name': 'Home Tofa', 'role': 'owner', 'online': true, 'connection_type': 'direct', 'libraries': [], 'library_ids': []},
              {'id': 'srv-b', 'name': 'Friend Tofa', 'role': 'member', 'online': true, 'connection_type': 'direct', 'libraries': [], 'library_ids': []},
            ],
            'total': 2,
            'limit': 50,
            'offset': 0,
          }));
        } else if (req.method == 'GET' && path == '/servers/srv-a/connection-info') {
          req.response.write(jsonEncode({
            'online': true,
            'connection_type': 'direct',
            'connect_url': urlA,
            'proxy_url': null,
            'proxy_available': false,
            'candidates': [
              {'type': 'lan-direct', 'url': urlA, 'stagger_ms': 0, 'available': true},
            ],
          }));
        } else if (req.method == 'GET' && path == '/servers/srv-b/connection-info') {
          req.response.write(jsonEncode({
            'online': true,
            'connection_type': 'direct',
            'connect_url': urlB,
            'proxy_url': null,
            'proxy_available': false,
            'candidates': [
              {'type': 'wan-direct', 'url': urlB, 'stagger_ms': 0, 'available': true},
            ],
          }));
        } else if (req.method == 'POST' && path == '/servers/srv-a/server-session') {
          req.response.write(jsonEncode({'access_token': 'srv-a-acc', 'refresh_token': 'srv-a-ref', 'token_type': 'Bearer', 'expires_in': 2592000}));
        } else if (req.method == 'POST' && path == '/servers/srv-b/server-session') {
          req.response.write(jsonEncode({'access_token': 'srv-b-acc', 'refresh_token': 'srv-b-ref', 'token_type': 'Bearer', 'expires_in': 2592000}));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      mediaServerA.listen((req) async {
        final path = req.uri.path;
        if (path == '/api/v1/auth/status') {
          req.response.write(jsonEncode({'claimed': true, 'server_id': 'srv-a', 'connect_url': cloudUrl, 'claim_pending': false}));
        } else if (path == '/api/v1/profiles') {
          req.response.write(jsonEncode([
            {'id': 'p-main', 'name': 'Main', 'is_primary': true, 'is_locked': false},
            {'id': 'p-test', 'name': 'Test', 'is_primary': false, 'is_locked': true},
          ]));
        } else if (req.method == 'POST' && path == '/api/v1/profiles/p-test/verify-pin') {
          final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
          lastVerifiedPin = body['pin'] as String?;
          if (lastVerifiedPin == '1234') {
            req.response.write(jsonEncode({'profile_token': 'ptok-a', 'expires_at': '2030-01-01T00:00:00Z'}));
          } else {
            req.response.statusCode = 401;
            req.response.write(jsonEncode({'error': 'invalid_pin'}));
          }
        } else if (path == '/api/v1/libraries') {
          req.response.write(jsonEncode([
            {'id': 'lib-m', 'name': 'Movies', 'library_kind': 'movie', 'media_type': 'movie', 'sort_order': 1},
          ]));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      mediaServerB.listen((req) async {
        final path = req.uri.path;
        if (path == '/api/v1/auth/status') {
          req.response.write(jsonEncode({'claimed': true, 'server_id': 'srv-b', 'connect_url': cloudUrl, 'claim_pending': false}));
        } else if (path == '/api/v1/profiles') {
          req.response.write(jsonEncode([
            {'id': 'p-b1', 'name': 'Guest A', 'is_primary': true, 'is_locked': false},
            {'id': 'p-b2', 'name': 'Guest B', 'is_primary': false, 'is_locked': false},
          ]));
        } else if (path == '/api/v1/libraries') {
          req.response.write(jsonEncode([
            {'id': 'lib-tv', 'name': 'Shows', 'library_kind': 'tv', 'media_type': 'tv', 'sort_order': 1},
          ]));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final sentSources = <media.MediaSource>[];
      final s = Session(
        openAccount: (id) => tofaAccount(
          clientId: id,
          productName: 'Lucarne',
          appVersion: '0.1.0',
          text: t,
          cloudUrl: cloudUrl,
          settings: mem,
          currentRun: () async => 'run-1',
        ),
        sendMediaSourceForTest: (src) async => sentSources.add(src),
      );
      addTearDown(s.dispose);

      // Start signs in via device code (1 pending poll, then approved) -> selects srv-a -> shows profiles of srv-a.
      await s.start();
      expect(devicePolls, 2);
      expect(s.phase, Phase.users);
      expect(s.users.map((u) => u.name).toList(), ['Main', 'Test']);
      expect(s.servers.map((sv) => sv.name).toList(), ['Home Tofa', 'Friend Tofa']);

      // Wrong PIN fails with 401; right PIN connects to srv-a.
      await expectLater(s.pickUser(s.users[1], '0000'), throwsA(isA<media.ServerError>()));
      await s.pickUser(s.users[1], '1234');
      expect(lastVerifiedPin, '1234');
      expect(s.phase, Phase.ready);
      expect(s.serverId, 'srv-a');
      expect(s.user?.name, 'Test');
      expect(s.libraries.single.title, 'Movies');
      expect(sentSources.last.headers['X-Profile-Token'], 'ptok-a');

      // Switch to srv-b -> shows srv-b's profiles; backing out with keepUser() reverts to srv-a.
      await s.chooseServer('srv-b');
      expect(s.phase, Phase.users);
      expect(s.users.map((u) => u.name).toList(), ['Guest A', 'Guest B']);
      expect(s.keepUser(), isTrue);
      expect(s.phase, Phase.ready);
      expect(s.serverId, 'srv-a');
      expect(mem.data['serverId'], 'srv-a');
      expect(s.lastUser, 'p-test');
      expect(s.users.map((u) => u.name), ['Main', 'Test']);

      // Switch to srv-b again and pick Guest B -> ready on srv-b.
      await s.chooseServer('srv-b');
      expect(s.phase, Phase.users);
      await s.pickUser(s.users[1]);
      expect(s.phase, Phase.ready);
      expect(s.serverId, 'srv-b');
      expect(mem.data['serverId'], 'srv-b');
      expect(s.user?.name, 'Guest B');
      expect(s.libraries.single.title, 'Shows');
    });

    // Server A is down, B answers at once and C late. Every profile is locked,
    // and a server only knows its own.
    Future<({Session session, List<String> pins, _MemStore store})> slowThirdServer() async {
      final prevStore = store;
      final prevConfig = appConfig;
      final mem = _MemStore({
        'clientId': 'c-tofa-2',
        'serverId': 'srv-a',
        'tofaCloud': {'access': 'cloud-acc', 'refresh': 'cloud-ref'},
        'tofaServers': {
          for (final s in ['a', 'b', 'c']) 'srv-$s': {'access': 'acc-$s', 'refresh': 'ref-$s'},
        },
      });
      store = mem;
      configureApp(const AppConfig(product: 'Lucarne', serverKind: tofaServer));
      addTearDown(() {
        store = prevStore;
        configureApp(prevConfig);
      });

      Future<String> serve(FutureOr<Object?> Function(HttpRequest req) reply) async {
        final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => http.close(force: true));
        http.listen((req) async {
          final body = await reply(req);
          if (body == null) req.response.statusCode = 404;
          req.response.write(jsonEncode(body ?? {'error': 'not_found'}));
          await req.response.close();
        });
        return 'http://127.0.0.1:${http.port}';
      }

      final pins = <String>[];
      final urls = {'srv-a': 'http://127.0.0.1:1'};
      for (final id in ['b', 'c']) {
        urls['srv-$id'] = await serve((req) async {
          final path = req.uri.path;
          if (path == '/api/v1/auth/status') {
            if (id == 'c') await Future<void>.delayed(const Duration(milliseconds: 200));
            return {'server_id': 'srv-$id'};
          }
          if (path == '/api/v1/profiles') {
            return [
              {'id': '$id-1', 'name': '$id one', 'is_primary': true, 'is_locked': true},
              {'id': '$id-2', 'name': '$id two', 'is_primary': false, 'is_locked': true},
            ];
          }
          if (path.endsWith('/verify-pin')) {
            pins.add('$id: ${path.split('/')[4]}');
            return path.contains('/$id-') ? {'profile_token': 'ptok-$id'} : null;
          }
          return path == '/api/v1/libraries' ? <Object?>[] : null;
        });
      }
      final cloudUrl = await serve((req) {
        final path = req.uri.path;
        if (path == '/v1/me') return {'identity_id': 'id-1'};
        if (path == '/servers') {
          return {
            'items': [for (final id in urls.keys) {'id': id, 'name': id, 'role': 'owner', 'online': true}],
          };
        }
        if (!path.endsWith('/connection-info')) return null;
        return {
          'proxy_available': false,
          'candidates': [{'type': 'lan-direct', 'url': urls[path.split('/')[2]], 'available': true}],
        };
      });
      final s = Session(
        openAccount: (id) => tofaAccount(
          clientId: id,
          productName: 'Lucarne',
          appVersion: '0.1.0',
          text: t,
          cloudUrl: cloudUrl,
          settings: mem,
          currentRun: () async => 'run-1',
        ),
        sendMediaSourceForTest: (_) async {},
      );
      addTearDown(s.dispose);
      return (session: s, pins: pins, store: mem);
    }

    test('a fallback server keeps its profiles when another answers later and preserves savedServer', () async {
      final (session: s, :pins, store: mem) = await slowThirdServer();
      await s.start();
      expect(s.users.map((u) => u.name), ['b one', 'b two']);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await s.pickUser(s.users.first, '1234');
      expect(pins, ['b: b-1']);
      expect(s.phase, Phase.ready);
      expect(s.serverId, 'srv-b');
      expect(mem.data['serverId'], 'srv-a');
    });

    test('the last server chosen wins when an earlier choice answers later and updates savedServer', () async {
      final (session: s, :pins, store: mem) = await slowThirdServer();
      await s.start();
      final slow = s.chooseServer('srv-c');
      await s.chooseServer('srv-b');
      await slow;
      expect(s.users.map((u) => u.name), ['b one', 'b two']);
      await s.pickUser(s.users.first, '1234');
      expect(pins, ['b: b-1']);
      expect(s.serverId, 'srv-b');
      expect(mem.data['serverId'], 'srv-b');
    });
  });

  group('TofaProvider, playback, QuickView & Watchlist', () {
    Future<tofa_provider.TofaProvider> withServer(Object? Function(HttpRequest req) reply) async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      http.listen((req) async {
        await req.drain<void>();
        final body = reply(req);
        if (body == null) req.response.statusCode = 404;
        req.response.write(jsonEncode(body));
        await req.response.close();
      });
      final base = 'http://127.0.0.1:${http.port}';
      final client = tofa_client.ClientConfig(cloudUrl: base);
      addTearDown(() => client.dispose(force: true));
      final cloud = tofa_client.CloudSession('cloud', 'refresh', (_) async {}, client: client);
      final session = tofa_client.ServerSession('one', 'access', 'refresh', cloud, (_) async {});
      return tofa_provider.TofaProvider(tofa_client.Server(base, 'one', 'Home', session, local: true), t);
    }

    test('autoplay skips episodes without a playable file and never substitutes another episode', () async {
      final provider = await withServer((req) => switch (req.uri.path) {
        '/api/v1/media/show' => {
          'id': 'show',
          'seasons': [
            {
              'id': 'season',
              'season_number': 1,
              'episodes': [
                for (var n = 1; n <= 4; n++)
                  {
                    'id': 'e$n',
                    'episode_number': n,
                    'files': [
                      if (n != 2) {'id': 'f$n', 'available': n == 1},
                      if (n == 4) {'id': 'alternate'},
                    ],
                  },
              ],
            },
          ],
        },
        '/api/v1/media/progress/batch' => {'items': []},
        _ => null,
      });
      final pb = provider.playback;
      media.ItemSource episode(int n) => media.ItemSource('show~e~e$n', continuous: true);
      final built = await pb.queue(episode(1));
      expect(built.queue.total, 2);
      expect(built.queue.entries.map((e) => e.item.number), [1, 4]);
      expect((await pb.queue(episode(4))).first.entry, '1');
      expect((await pb.around(built.queue.id, '1')).entries.last.item.versions!.single.id, 'alternate');
      await expectLater(pb.queue(episode(3)), throwsStateError);
    });

    test('resume and completion follow the played file even when the first file is unavailable', () async {
      final calls = <String>[];
      final provider = await withServer((req) {
        final path = req.uri.path;
        calls.add('${req.method} $path');
        return switch (path) {
          '/api/v1/media/movie' => {
            'id': 'movie',
            'media_type': 'movie',
            'files': [
              {'id': 'offline', 'available': false},
              {'id': 'first', 'duration_ms': 100000},
              {'id': 'second', 'duration_ms': 200000},
              {'id': 'unplayed'},
            ],
          },
          '/api/v1/media/progress/batch' => {
            'items': [
              {'media_file_id': 'offline', 'position_ms': 5000},
              {'media_file_id': 'first', 'position_ms': 10000},
              {'media_file_id': 'second', 'position_ms': 60000},
            ],
          },
          '/api/v1/media/first/quickview' => {'levels': []},
          '/api/v1/media/second/progress' => {'completed': false},
          '/api/v1/media/second/watched' => {},
          _ => null,
        };
      });
      final movie = (await provider.item('movie'))!;
      expect(movie.position, 10000);
      expect(movie.withVersionProgress(2).position, isNull);
      final played = movie.withVersionProgress(1);
      expect(played.position, 60000);
      expect(played.duration, 200000);
      calls.clear();
      expect(await provider.playback.ensureWatched(played, 1), isTrue);
      expect(calls, ['GET /api/v1/media/second/progress', 'PUT /api/v1/media/second/watched']);
    });

    test('switching episode versions clears a completed file’s resume point', () {
      final episode = tofa_convert.episodesOf({'id': 'show'}, {
        'id': 'season',
        'episodes': [
          {
            'id': 'ep',
            'files': [{'id': 'first'}, {'id': 'second'}],
          },
        ],
      }, {
        'first': {'position_ms': 10000},
        'second': {'position_ms': 90000, 'completed': true},
      }).single;
      expect(episode.position, 10000);
      final completed = episode.withVersionProgress(1);
      expect(completed.position, isNull);
      expect(completed.plays, 1);
      expect(completed.withVersionProgress(0).position, 10000);
    });

    for (final outcome in ['failure', 'reuse', 'replace', 'overlap']) {
      test('stream replacement keeps progress and closes only retired sessions ($outcome)', () async {
        final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => http.close(force: true));
        final base = 'http://127.0.0.1:${http.port}';
        final progress = <String>[], deleted = <String>[];
        final pending = Completer<void>(), release = Completer<void>(), retired = Completer<void>();
        var requests = 0;
        http.listen((req) async {
          await req.drain<void>();
          final path = req.uri.path;
          if (path == '/api/v1/stream/file/info') {
            final n = ++requests;
            if (n == 2 && outcome == 'overlap') {
              pending.complete();
              await release.future;
            }
            if (n == 2 && outcome == 'failure') {
              req.response.statusCode = 503;
            } else {
              final id = outcome == 'reuse' ? 'a' : 'abc'[n - 1];
              req.response.write(jsonEncode({'stream_url': '/play/$id', 'session_id': id, 'session_token': 'token'}));
            }
          } else {
            if (path.endsWith('/progress')) progress.add(req.uri.pathSegments[4]);
            if (req.method == 'DELETE') {
              deleted.add(req.uri.pathSegments.last);
              if (deleted.length == (outcome == 'overlap' ? 2 : 1)) retired.complete();
            }
            req.response.statusCode = 204;
          }
          await req.response.close();
        });
        final client = tofa_client.ClientConfig(cloudUrl: base);
        addTearDown(() => client.dispose(force: true));
        final cloud = tofa_client.CloudSession('cloud', 'refresh', (_) async {}, client: client);
        final session = tofa_client.ServerSession('one', 'access', 'refresh', cloud, (_) async {});
        final server = tofa_client.Server(base, 'one', 'Home', session, local: true);
        final playback = tofa_provider.TofaProvider(server, t).playback;
        final item = media.Item(id: 'movie', title: 'Movie', kind: media.Kind.movie, versions: [tofa_convert.fileVersion({'id': 'file'})]);
        Future<media.MediaStream> seek(int at) => playback.stream(
          item: item, version: 0, session: 'play', at: at, direct: false, quality: media.qualities[1], audio: 0, subtitle: 0,
        );
        await seek(0);
        if (outcome == 'failure') {
          await expectLater(seek(90000), throwsA(isA<media.ServerError>()));
        } else if (outcome == 'overlap') {
          final firstSeek = seek(50000);
          await pending.future;
          await seek(90000);
          release.complete();
          await firstSeek;
        } else {
          await seek(90000);
        }
        await playback.report(item: item, session: 'play', state: media.PlayState.playing, time: 91000, duration: 120000);
        final active = switch (outcome) { 'replace' => 'b', 'overlap' => 'c', _ => 'a' };
        expect(progress, [active]);
        if (active != 'a') await retired.future.timeout(const Duration(seconds: 3));
        expect(deleted, isNot(contains(active)));
        await playback.stopStream('play');
        expect(progress, [active, active]);
        expect(deleted, unorderedEquals(['a', if (active != 'a') 'b', if (active == 'c') 'c']));
      });
    }

    test('asks for progress again after the request fails', () async {
      var asked = 0;
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      http.listen((req) async {
        final path = req.uri.path;
        if (path == '/api/v1/media/m1') {
          req.response.write(jsonEncode({
            'id': 'm1',
            'media_type': 'movie',
            'title': 'Alpha',
            'files': [{'id': 'f1', 'media_id': 'm1', 'duration_ms': 7200000}],
          }));
        } else if (path == '/api/v1/media/progress/batch' && ++asked > 1) {
          req.response.write(jsonEncode({
            'items': [{'media_file_id': 'f1', 'position_ms': 90000, 'completed': false}],
          }));
        } else {
          req.response.statusCode = path.endsWith('/batch') ? 500 : 404;
        }
        await req.response.close();
      });
      final base = 'http://127.0.0.1:${http.port}';
      final client = tofa_client.ClientConfig(product: 'Lucarne', version: '0.1.0', cloudUrl: base);
      addTearDown(() => client.dispose(force: true));
      final cloud = tofa_client.CloudSession('c-acc', 'c-ref', (_) async {}, client: client);
      final sess = tofa_client.ServerSession('srv-1', 's-acc', 's-ref', cloud, (_) async {}, client: client);
      final server = tofa_client.Server(base, 'srv-1', 'Home Tofa', sess, local: true, profile: 'p1', client: client);
      final provider = tofa_provider.TofaProvider(server, (k, [v = const {}]) => k);

      expect((await provider.item('m1'))!.position, isNot(90000));
      expect((await provider.item('m1'))!.position, 90000);
      await provider.item('m1');
      expect(asked, 2);
    });

    test('maps catalog, page stitching, QuickView markers/chapters/thumbs, playback ticks and watchlist', () async {
      final recordedBodies = <String, List<Map<String, dynamic>>>{};
      final recordedQueries = <String, List<Map<String, String>>>{};
      var rotatedSent = false;
      var sheetUrl = '/api/v1/media/f1/quickview/v2/g1/fine/{n}.{ext}';

      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      final base = 'http://127.0.0.1:${http.port}';

      http.listen((req) async {
        final path = req.uri.path;
        (recordedQueries[path] ??= []).add(req.uri.queryParameters);
        Map<String, dynamic>? reqBody;
        if (req.method == 'POST' || req.method == 'PUT') {
          final text = await utf8.decoder.bind(req).join();
          if (text.isNotEmpty) {
            reqBody = jsonDecode(text) as Map<String, dynamic>;
            (recordedBodies[path] ??= []).add(reqBody);
          }
        }

        if (path == '/api/v1/media' && req.uri.queryParameters['page'] == '1') {
          req.response.write(jsonEncode({
            'items': [
              {'id': 'm1', 'media_type': 'movie', 'title': 'Alpha', 'tmdb_id': 101, 'genres': ['Sci-Fi'], 'poster_path': '/api/v1/artwork/m1/poster'},
              {'id': 'm2', 'media_type': 'movie', 'title': 'Beta', 'tmdb_id': 102, 'genres': ['Sci-Fi']},
            ],
            'page': 1,
            'per_page': 2,
            'total': 3,
            'total_pages': 2,
          }));
        } else if (path == '/api/v1/media' && req.uri.queryParameters['page'] == '2') {
          req.response.write(jsonEncode({
            'items': [
              {'id': 'm3', 'media_type': 'movie', 'title': 'Gamma', 'tmdb_id': 103, 'genres': ['Sci-Fi']},
            ],
            'page': 2,
            'per_page': 2,
            'total': 3,
            'total_pages': 2,
          }));
        } else if (path == '/api/v1/media/m1') {
          req.response.write(jsonEncode({
            'id': 'm1',
            'library_id': 'lib-1',
            'media_type': 'movie',
            'title': 'Alpha',
            'sort_title': 'Alpha',
            'release_date': '2024-05-01',
            'runtime_minutes': 120,
            'content_rating': 'PG-13',
            'imdb_rating': 8.4,
            'genres': ['Sci-Fi'],
            'cast': [{'name': 'Jane Doe', 'role': 'Lead'}],
            'crew': [{'name': 'John Dir', 'job': 'Director'}],
            'studios': ['Studio X'],
            'locked_fields': [],
            'metadata_retry_count': 0,
            'match_ignored': false,
            'provider_ids': [{'provider': 'tmdb', 'provider_id': '101'}],
            'files': [
              {
                'id': 'f1',
                'media_id': 'm1',
                'file_path': '/media/alpha.mkv',
                'available': true,
                'container': 'mkv',
                'video_codec': 'hevc',
                'bitrate': 25000000,
                'duration_ms': 7200000,
                'active_width': 3840,
                'active_height': 2160,
                'dolby_vision_profile': 8,
                'dolby_vision_bl_compat_id': 1,
                'format': {
                  'resolution_label': '4K',
                  'is_4k': true,
                  'video': {'dynamic_range': 'dolby_vision', 'label': 'Dolby Vision', 'short_label': 'DV'},
                  'audio': {'format': 'atmos', 'carrier': 'truehd', 'channels_label': '7.1', 'label': 'TrueHD Atmos 7.1', 'short_label': 'Atmos', 'lossless': true, 'track_index': 0},
                  'audio_tracks': [
                    {'format': 'atmos', 'carrier': 'truehd', 'channels_label': '7.1', 'label': 'TrueHD Atmos 7.1', 'short_label': 'Atmos', 'lossless': true, 'track_index': 0},
                  ],
                },
                'audio_tracks': [
                  {'index': 0, 'codec': 'truehd', 'language': 'eng', 'title': 'Main', 'channels': 8, 'atmos': true},
                ],
                'subtitle_tracks': [
                  {'index': 0, 'codec': 'subrip', 'language': 'eng', 'title': 'English', 'forced': false, 'sdh': true, 'external': true},
                ],
              },
            ],
          }));
        } else if (path == '/api/v1/media/progress/batch') {
          req.response.write(jsonEncode({
            'items': [
              {'media_file_id': 'f1', 'position_ms': 90000, 'completed': false, 'profile_id': 'p1', 'user_id': 'u1'},
            ],
          }));
        } else if (path == '/api/v1/media/f1/quickview') {
          req.response.write(jsonEncode({
            'media_file_id': 'f1',
            'generated_at': '2026-01-01T00:00:00Z',
            'tiles': [],
            'levels': [
              {
                'level': 'fine',
                'generation': 'g1',
                'spacing_ms': 5000,
                'frame_width': 320,
                'frame_height': 180,
                'grid_cols': 5,
                'grid_rows': 5,
                'frame_count': 60,
                'sheet_count': 3,
                'complete': true,
                'sheet_url': sheetUrl,
                'frames_url': '/api/v1/media/f1/quickview/v2/g1/fine/frames.bin',
              },
            ],
            'segments': [
              {'id': 'seg-1', 'segment_type': 'intro', 'start_ticks': 100000000, 'end_ticks': 700000000, 'provider_id': 'auto'},
              {'id': 'seg-2', 'segment_type': 'outro', 'start_ticks': 71000000000, 'end_ticks': 71980000000, 'provider_id': 'auto'},
            ],
            'chapters': [
              {'chapter_index': 0, 'title': 'Opening', 'start_ticks': 0, 'image_tag': 't0', 'image_rel_path': 'c0.jpg', 'source': 'file'},
              {'chapter_index': 1, 'title': 'Act I', 'start_ticks': 6000000000, 'image_tag': null, 'image_rel_path': null, 'source': 'file'},
            ],
          }));
        } else if (path == '/api/v1/stream/f1/info') {
          final isTranscode = req.uri.queryParameters['force_method'] == 'Transcode';
          req.response.write(jsonEncode({
            'media_file_id': 'f1',
            'play_method': isTranscode ? 'Transcode' : 'DirectPlay',
            'decision_mode': isTranscode ? 'HlsFullTranscode' : 'DirectFile',
            'stream_url': isTranscode ? '/api/v1/stream/s/sess-1/master.m3u8?st=tok-1' : '/api/v1/stream/f1/direct?st=tok-1',
            'session_id': 'sess-1',
            'session_token': 'tok-1',
            'start_position_ticks': isTranscode ? 900000000 : 0,
            'generation': isTranscode
                ? {'generation_id': 'gen-1', 'session_id': 'sess-1', 'session_token': 'tok-1', 'stream_url': '/api/v1/stream/s/sess-1/master.m3u8?st=tok-1', 'play_method': 'Transcode', 'decision_mode': 'HlsFullTranscode', 'player_clock_basis': 'stream_local', 'stream_start_content_ticks': 900000000, 'initial_player_seek_ticks': 0, 'subtitle': null}
                : null,
            'transcode_reasons': isTranscode ? ['Bitrate exceeds limit'] : [],
            'transcode_reason_codes': [],
            'decision_trace_id': 'tr-1',
            'subtitle_tracks': [{'index': 0, 'codec': 'subrip', 'language': 'eng', 'title': 'English', 'forced': false}],
            'burn_in_subtitle_tracks': [],
            'font_attachments': [],
            'audio_tracks': [],
            'quality_tiers': [],
          }));
        } else if (path == '/api/v1/stream/s/sess-1/progress') {
          if (!rotatedSent) {
            rotatedSent = true;
            req.response.headers.set('X-Profile-Token', 'rotated-ptok');
          }
          req.response.statusCode = 204;
        } else if (path == '/api/v1/stream/s/sess-1/stopped' || (req.method == 'DELETE' && path == '/api/v1/stream/s/sess-1')) {
          req.response.statusCode = 204;
        } else if (path == '/api/v1/users/me/watchlist') {
          req.response.write(jsonEncode([
            {'title': 'Alpha', 'media_type': 'movie', 'tmdb_id': 101, 'media_id': 'm1', 'owned': true, 'genres': ['Sci-Fi'], 'added_at': '2026-01-01T00:00:00Z'},
            {'title': 'Unowned', 'media_type': 'movie', 'tmdb_id': 999, 'media_id': null, 'owned': false, 'genres': [], 'added_at': '2026-01-02T00:00:00Z'},
          ]));
        } else if (path == '/api/v1/media/by-tmdb/batch') {
          req.response.write(jsonEncode({
            'results': [
              {'tmdb_id': 101, 'media_type': 'movie', 'media_id': 'm1', 'files': []},
            ],
          }));
        } else if (path == '/api/v1/discovery/detail/movie/999') {
          req.response.write(jsonEncode({'title': 'Unowned', 'overview': 'Coming soon', 'release_date': '2026-07-01', 'genres': ['Drama']}));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      String? rotatedToken;
      final client = tofa_client.ClientConfig(product: 'Lucarne', version: '0.1.0', cloudUrl: base);
      addTearDown(() => client.dispose(force: true));
      final cloud = tofa_client.CloudSession('c-acc', 'c-ref', (_) async {}, client: client);
      final sess = tofa_client.ServerSession('srv-1', 's-acc', 's-ref', cloud, (_) async {}, client: client);
      final server = tofa_client.Server(
        base,
        'srv-1',
        'Home Tofa',
        sess,
        local: true,
        profile: 'p1',
        profileToken: 'ptok-1',
        onProfileTokenRotated: (tok) async => rotatedToken = tok,
        client: client,
      );
      final provider = tofa_provider.TofaProvider(server, (k, [v = const {}]) => k);

      expect(provider.features.hdrFilter, isTrue);
      expect(provider.features.contentRatingFilter, isFalse);
      expect(provider.features.savedTracks, isFalse);
      expect(provider.features.collections, isFalse);

      // Page-stitching across 1-based pages: start=1, size=2 spans page 1 item[1] and page 2 item[0].
      final page = await provider.titles('lib-1', const media.TitleQuery(), const media.PageRange(1, 2));
      expect(page.total, 3);
      expect(page.items.map((i) => i.id).toList(), ['m2', 'm3']);

      // Detail + QuickView markers/chapters + batch progress + DV/Atmos metadata.
      final movie = (await provider.item('m1'))!;
      expect(movie.guid, 'tmdb://movie/101');
      expect(movie.position, 90000);
      expect(movie.versions!.single.video!.range, media.Range.dv);
      expect(movie.versions!.single.video!.dvProfile, 8);
      expect(movie.versions!.single.video!.dvCompat, 1);
      expect(movie.versions!.single.audio!.single.atmos, isTrue);
      expect(movie.versions!.single.thumbs, isTrue);
      expect(movie.markers!.length, 2);
      expect(movie.markers!.first.kind, media.MarkerKind.intro);
      expect(movie.markers!.first.start, 10000);
      expect(movie.markers!.last.kind, media.MarkerKind.credits);
      expect(movie.markers!.last.isFinal, isTrue);
      expect(movie.chapters!.length, 2);
      expect(movie.chapters!.first.image?.path, '/api/v1/media/f1/quickview/chapters/0');

      // Relative cached artwork resolves under /cache/ with ?w=&h= and Bearer auth;
      // client-side blur flag is preserved on UrlImage.
      final cachedPoster = provider.image(const media.ArtRef('images/posters/abc.jpg'), 360, 540) as media.UrlImage;
      expect(cachedPoster.url, '$base/cache/images/posters/abc.jpg?w=360&h=540');
      expect(cachedPoster.headers?['Authorization'], 'Bearer s-acc');
      expect(cachedPoster.blur, isFalse);

      final blurred = provider.image(const media.ArtRef('/api/v1/artwork/m1/poster'), 400, 225, blur: true) as media.UrlImage;
      expect(blurred.blur, isTrue);
      expect(blurred.url, contains('w=400'));
      expect(blurred.headers?['Authorization'], 'Bearer s-acc');

      // Combined 4K + HDR filter uses Tofa's single quality token `uhd4k_hdr`.
      await provider.titles(
        'lib-1',
        const media.TitleQuery(filters: {media.FilterField.resolution: 'uhd4k', media.FilterField.hdr: '1'}),
        const media.PageRange(0, 2),
      );
      expect(recordedQueries['/api/v1/media']!.last['quality'], 'uhd4k_hdr');

      // QuickView v2 TileSheetThumbs.
      final thumbs = (await provider.playback.thumbs(movie, 0))!;
      final frame = thumbs.frameAt(130.0) as media.TileFrame;
      expect(frame.headers?['X-Profile-Token'], 'ptok-1');
      // 130s / 5s = index 26 -> sheet 1 (25 per sheet), place 1 (col 1, row 0).
      expect(frame.url, '$base/api/v1/media/f1/quickview/v2/g1/fine/1.webp');
      expect(frame.tile.column, 1);
      expect(frame.tile.row, 0);

      sheetUrl = 'https://images.example.com/sheets/{n}.{ext}';
      server.cache.clear();
      final external = (await provider.playback.thumbs(movie, 0))!.frameAt(0) as media.TileFrame;
      expect(external.url, 'https://images.example.com/sheets/0.webp');
      expect(external.headers, isNull);

      // Direct stream + progress in 100ns ticks + rotated profile token capture.
      final direct = await provider.playback.stream(
        item: movie,
        version: 0,
        session: 'play-1',
        at: 0,
        direct: true,
        quality: media.qualities.first,
        audio: 1,
        subtitle: 0,
      );
      expect(direct.path, '/api/v1/stream/f1/direct?st=tok-1');
      expect(recordedQueries['/api/v1/stream/f1/info']!.first['resume_ticks'], '0');

      await provider.playback.report(item: movie, session: 'play-1', state: media.PlayState.playing, time: 60000, duration: 7200000);
      expect(recordedBodies['/api/v1/stream/s/sess-1/progress']!.last['position_ticks'], 60000 * tofa_convert.ticksPerMs);
      expect(rotatedToken, 'rotated-ptok');
      expect(server.profileToken, 'rotated-ptok');

      // Transcoded stream carries offset from stream_start_content_ticks and external subtitle file.
      final transcoded = await provider.playback.stream(
        item: movie,
        version: 0,
        session: 'play-1',
        at: 90000,
        direct: false,
        quality: media.qualities[3],
        audio: 1,
        subtitle: 1,
      );
      expect(transcoded.offset, 90000);
      expect(transcoded.burnt, isFalse);
      expect(transcoded.subtitleFile, '/api/v1/stream/s/sess-1/subtitles/0/full.vtt?st=tok-1');
      // Clean up active and retiring stream sessions before tearDown closes the fake server.
      await provider.playback.stopStream('play-1');

      // Watchlist.
      expect(provider.watchlist.service, 'Home Tofa');
      final wlItems = await provider.watchlist.items();
      expect(wlItems.length, 2);
      final copies = await provider.watchlist.copies(['tmdb://movie/101', 'tmdb://movie/999']);
      expect(copies.keys, ['tmdb://movie/101']);
      expect(copies['tmdb://movie/101']!.id, 'm1');
      final remote = await provider.watchlist.details('tmdb://movie/999');
      expect(remote?.title, 'Unowned');
    });

    test('transcoded subtitleFile URL-encodes special characters in session_token', () async {
      const token = 'a+b/c=d&e=1#f';
      final provider = await withServer((req) {
        if (req.uri.path == '/api/v1/stream/f1/info') {
          return {
            'stream_url': '/api/v1/stream/s/sess-2/master.m3u8?st=${Uri.encodeQueryComponent(token)}',
            'session_id': 'sess-2',
            'session_token': token,
            'play_method': 'Transcode',
            'subtitle_tracks': [
              {'index': 0, 'codec': 'subrip'},
            ],
          };
        }
        return {};
      });
      final item = media.Item(
        id: 'm1',
        kind: media.Kind.movie,
        title: 'Movie',
        versions: const [
          media.Version(
            id: 'f1',
            thumbs: false,
            file: media.FileRef('f1', '/api/v1/stream/f1'),
            subtitles: [
              media.SubtitleStream(id: 1, index: 0, codec: 'srt', forced: false, hearingImpaired: false, selected: false),
            ],
          ),
        ],
      );
      final stream = await provider.playback.stream(
        item: item,
        version: 0,
        session: 'play-2',
        at: 0,
        direct: false,
        quality: media.qualities[3],
        audio: 0,
        subtitle: 1,
      );
      final parsed = Uri.parse('http://example.invalid${stream.subtitleFile}');
      expect(parsed.queryParameters['st'], token);
      expect(parsed.fragment, isEmpty);
      await provider.playback.stopStream('play-2');
    });
  });
}
