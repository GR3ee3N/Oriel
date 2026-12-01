import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_silo/src/client.dart';
import 'package:oriel_silo/src/provider.dart';

void main() {
  test('Kodi plays with the selected profile after the household token rotates', () async {
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    final address = 'http://127.0.0.1:${api.port}';
    var token = 'first';
    var refreshes = 0;
    api.listen((req) async {
      final reply = req.response;
      if (req.uri.path == '/api/v2/auth/refresh') {
        refreshes++;
        reply.write(jsonEncode({'access_token': token, 'refresh_token': 'renewed'}));
      } else if (req.headers.value('Authorization') != 'Bearer $token') {
        reply.statusCode = HttpStatus.unauthorized;
        reply.write('{"type":"invalid_token"}');
      } else if (req.uri.path == '/movie') {
        if (req.headers.value('X-Profile-Id') == 'viewer' && req.headers.value('X-Profile-Token') == 'proof') {
          reply.write('video');
        } else {
          reply.statusCode = HttpStatus.forbidden;
        }
      } else {
        reply.write('{}');
      }
      await reply.close();
    });

    final portFinder = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = portFinder.port;
    await portFinder.close();
    final proxy = await Process.start('python3', ['addon/proxy.py', '$port']);
    final replies = StreamIterator(proxy.stdout.transform(utf8.decoder).transform(const LineSplitter()));
    addTearDown(() async {
      await proxy.stdin.close();
      await replies.cancel();
      await proxy.exitCode;
    });
    expect(await replies.moveNext(), isTrue);
    expect(replies.current, 'ready');

    String? saved;
    final login = Login(token, 'refresh', (login) async => saved = login.access);
    final profile = Server(address, 'id', 'test', login, profile: 'viewer', profileToken: 'proof');
    final household = Server(address, 'id', 'test', login);
    final source = SiloProvider(profile, (key, [vars = const {}]) => key).mediaSource();
    var failUpdate = false;
    source.sendToProxy = (source) async {
      if (failUpdate) throw StateError('proxy unavailable');
      proxy.stdin.writeln(jsonEncode({'base': source.base, 'headers': source.headers}));
      await proxy.stdin.flush();
      expect(await replies.moveNext(), isTrue);
      expect(replies.current, 'ok');
    };
    await source.sendToProxy!(source);

    final kodi = HttpClient();
    addTearDown(() => kodi.close(force: true));
    Future<String> play() async {
      final req = await kodi.getUrl(Uri.parse('http://127.0.0.1:$port/movie'));
      final reply = await req.close();
      expect(reply.statusCode, HttpStatus.ok);
      return reply.transform(utf8.decoder).join();
    }

    expect(await play(), 'video');
    token = 'second';
    await Future.wait([household.get('/profiles'), profile.get('/home')]);
    expect(refreshes, 1);
    expect(saved, token);
    expect(await play(), 'video');

    token = 'third';
    failUpdate = true;
    await expectLater(household.get('/profiles'), throwsStateError);
    failUpdate = false;
    await profile.get('/home');
    expect(refreshes, 2);
    expect(await play(), 'video');
  });
}
