import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';
import 'package:oriel_plex/oriel_plex.dart';

/// Sends every connection, such as those to plex.tv, to a local server.
class _Redirect extends HttpOverrides {
  _Redirect(this.port);
  final int port;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..connectionFactory = (_, _, _) => Socket.startConnect(InternetAddress.loopbackIPv4, port);
}

void main() {
  late Directory dir;
  late Store prevStore;
  late HttpOverrides? prevOverrides;
  late HttpServer plexTv;
  late List<String> asked;
  late Completer<void> gate;
  late Map<String, String> names;

  Future<Account> open() => plexAccount(
        clientId: 'device', productName: 'Oriel', appVersion: 'test',
        text: (key, [vars = const {}]) => key, currentRun: () async => 'run',
      );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('oriel-plex-');
    prevStore = store;
    store = Store(File('${dir.path}/store.json'));
    await store.save({'accountToken': 'owner', 'userUuid': 'test', 'userToken': 'test-token'});
    asked = [];
    gate = Completer()..complete();
    names = {'owner': 'owner', 'test-token': 'test', 'kid-token': 'kid'};
    plexTv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    prevOverrides = HttpOverrides.current;
    HttpOverrides.global = _Redirect(plexTv.port);
    plexTv.listen((req) async {
      final token = req.headers.value('X-Plex-Token')!;
      asked.add('${req.uri.path} $token');
      await gate.future;
      final reply = req.response;
      final uuid = names[token];
      if (uuid == null) {
        reply.statusCode = HttpStatus.unauthorized;
      } else {
        reply.write(jsonEncode(switch (req.uri.path) {
          '/api/v2/user' => {'uuid': uuid, 'title': uuid, 'authToken': token, 'home': true},
          '/api/v2/home/users' => {'users': [for (final u in ['owner', 'test', 'kid']) {'uuid': u, 'title': u}]},
          '/api/v2/home/users/kid/switch' => {'uuid': 'kid', 'title': 'kid', 'authToken': 'kid-token'},
          _ => [{'name': "$uuid's server", 'clientIdentifier': 'id', 'provides': 'server', 'owned': true}],
        }));
      }
      await reply.close();
    });
  });

  tearDown(() async {
    HttpOverrides.global = prevOverrides;
    store = prevStore;
    await plexTv.close(force: true);
    await dir.delete(recursive: true);
  });

  const all = ['/api/v2/user owner', '/api/v2/home/users owner', '/api/v2/user test-token', '/api/v2/resources test-token'];

  test('resuming the last profile asks plex.tv for everything at once', () async {
    gate = Completer();
    final account = await open();
    final restored = account.restore();
    while (asked.length < all.length) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    gate.complete();
    expect(await restored, isTrue);
    expect(await account.profiles(), hasLength(3));
    expect((await account.resume(true))?.id, 'test');
    expect((await account.servers()).single.name, "test's server");
    expect(asked, unorderedEquals(all));

    // The replies served that start only.
    await account.profiles();
    await account.servers();
    expect(asked, hasLength(all.length + 2));
    account.dispose();
  });

  test('another profile gets its own servers', () async {
    final account = await open();
    await account.restore();
    final kid = (await account.profiles()).last;
    expect(await account.resume(false), isNull);
    await account.pick(kid);
    expect((await account.servers()).single.name, "kid's server");
    account.dispose();
  });

  test('a rejected sign-in or profile falls back to the code or the picker', () async {
    names.remove('test-token');
    final account = await open();
    expect(await account.restore(), isTrue);
    expect(await account.resume(true), isNull);
    account.dispose();
    names.clear();
    final signedOut = await open();
    expect(await signedOut.restore(), isFalse);
    signedOut.dispose();
  });
}
