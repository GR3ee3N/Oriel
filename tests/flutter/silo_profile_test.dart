import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';
import 'package:oriel_silo/src/account.dart';

void main() {
  late Directory dir;
  late Store settings;
  late HttpServer api;
  late String run, proof;
  late bool single;

  Future<Account> open() => siloAccount(
    clientId: 'device', productName: 'Cupola', appVersion: 'test',
    text: (key, [vars = const {}]) => key, settings: settings, currentRun: () async => run,
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cupola-profiles-');
    settings = Store(File('${dir.path}/store.json'));
    api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    run = 'first';
    single = false;
    proof = 'verified';
    await settings.save({
      'server': {'address': 'http://127.0.0.1:${api.port}', 'id': 'server', 'name': 'Silo'},
      'silo': {'access': 'access', 'refresh': 'refresh'},
    });
    api.listen((req) async {
      final reply = req.response;
      switch (req.uri.path) {
        case '/api/v2/profiles':
          reply.write(jsonEncode({'items': [
            {'id': 'viewer', 'name': 'Viewer', 'has_pin': true},
            if (!single) {'id': 'guest', 'name': 'Guest', 'has_pin': false},
          ]}));
        case '/api/v2/profiles/viewer/verify-pin':
          final input = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
          reply.write(jsonEncode(input['pin'] == '2468' ? {'valid': true, 'profile_token': proof} : {'valid': false}));
        case '/api/v2/user/libraries':
          if (req.headers.value('X-Profile-Id') != 'viewer' || req.headers.value('X-Profile-Token') != proof) {
            reply.statusCode = HttpStatus.forbidden;
            reply.write('{"type":"profile_verification_required"}');
          } else {
            reply.write('{"items":[]}');
          }
        case '/api/v2/auth/logout':
          reply.write('{}');
        default:
          reply.statusCode = HttpStatus.notFound;
      }
      await reply.close();
    });
  });
  tearDown(() async {
    await api.close(force: true);
    await dir.delete(recursive: true);
  });

  test('automatic sign-in resumes the unlocked profile and manual selection verifies each PIN', () async {
    final account = await open();
    final users = await account.profiles();
    expect(await account.resume(true), isNull);
    await account.pick(users.first, '2468');
    expect((await (await open()).resume(false))?.id, 'viewer');
    run = 'next';
    final reopened = await open();
    expect(await reopened.resume(false), isNull);
    expect((await reopened.resume(true))?.id, 'viewer');
    final media = (await reopened.connect('server')).mediaSource();
    expect(media.headers['X-Profile-Token'], proof);
    await expectLater(reopened.pick(users.first, '0000'), throwsA(isA<ServerError>()));
    await reopened.pick(users.last);
    expect((await settings.load())['profileToken'], isNull);
    expect((await (await open()).resume(true))?.id, 'guest');
    await expectLater(reopened.pick(users.first), throwsA(isA<ServerError>()));
  });

  test('a lone protected profile needs a valid server-issued unlock', () async {
    single = true;
    final account = await open();
    final only = (await account.profiles()).single;
    expect(only.protected, isTrue);
    expect(await account.resume(true), isNull);
    await account.pick(only, '2468');
    run = 'next';
    expect((await (await open()).resume(true))?.id, only.id);
    proof = 'changed-on-server';
    final reopened = await open();
    expect(await reopened.resume(true), isNull);
    expect((await settings.load())['profileToken'], isNull);
    await reopened.pick(only, '2468');
    await reopened.signOut();
    expect(await reopened.restore(), isFalse);
    expect((await settings.load())['profileToken'], isNull);
  });
}
