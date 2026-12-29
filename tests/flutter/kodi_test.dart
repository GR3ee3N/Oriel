import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_kodi/oriel_kodi.dart';

class _SlowOpenClient implements HttpClient {
  _SlowOpenClient(this.openCompleter);
  final Completer<HttpClientRequest> openCompleter;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) => openCompleter.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest implements HttpClientRequest {
  bool aborted = false;

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {
    aborted = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('Bridge survives reply-then-close, duplicate replies, bad frames, throwing listeners and sync encode errors', () async {
    final dir = await Directory.systemTemp.createTemp('oriel-bridge-');
    final sockPath = '${dir.path}/app.sock';
    final server = await ServerSocket.bind(InternetAddress(sockPath, type: InternetAddressType.unix), 0);
    final b = Bridge(path: sockPath, reconnectDelay: const Duration(milliseconds: 50));
    addTearDown(() async {
      b.close();
      await server.close();
      await dir.delete(recursive: true);
    });

    var connections = 0;
    final secondConnected = Completer<void>();
    final errors = <Object>[];

    server.listen((client) {
      connections++;
      final n = connections;
      if (n == 2 && !secondConnected.isCompleted) secondConnected.complete();
      utf8.decoder.bind(client).transform(const LineSplitter()).listen((line) async {
        final m = jsonDecode(line) as Map<String, dynamic>;
        final id = m['id'];
        if (m['cmd'] == 'exit-like') {
          // Duplicate reply + immediate close in the same turn.
          client.write('${jsonEncode({'reply': id, 'result': 'bye'})}\n');
          client.write('${jsonEncode({'reply': id, 'result': 'dup'})}\n');
          await client.flush();
          client.destroy();
        } else if (m['cmd'] == 'bad-frame-then-ok') {
          // Malformed state frame (audio index is String, not int), valid state triggering a throwing listener, then reply.
          client.write('${jsonEncode({'state': {'player': {'audio': [{'index': 'bad'}]}}})}\n');
          client.write('${jsonEncode({'state': {'run': 'r1'}})}\n');
          client.write('${jsonEncode({'reply': id, 'result': 'still-alive'})}\n');
          await client.flush();
        } else {
          client.write('${jsonEncode({'reply': id, 'result': 'ok-$n'})}\n');
          await client.flush();
        }
      });
    });

    await runZonedGuarded<Future<void>>(() async {
      b.connect();
      // Calling connect() twice must be idempotent.
      b.connect();

      final stopBad = b.onState((_) => throw StateError('listener boom'));
      addTearDown(stopBad);

      // 1. Sync jsonEncode error in call() must not leak _pending entry.
      await expectLater(() => b.call<void>('bad-json', {'x': Object()}), throwsA(isA<JsonUnsupportedObjectError>()));

      // 2. Bad state frame and throwing listener must not drop the connection or fail the call.
      final alive = await b.call<String>('bad-frame-then-ok');
      expect(alive, 'still-alive');

      // 3. Reply + duplicate reply + immediate socket close must not crash _listen().
      final bye = await b.call<String>('exit-like');
      expect(bye, 'bye');

      // 4. Reconnect loop must still be alive and reconnect to the server.
      await secondConnected.future.timeout(const Duration(seconds: 3));
      final after = await b.call<String>('ping');
      expect(after, 'ok-2');
    }, (e, _) => errors.add(e));

    expect(errors, isEmpty);
  });

  test('runHttp aborts a late-opening request after timeout and ignores late open errors', () async {
    final completer = Completer<HttpClientRequest>();
    final client = _SlowOpenClient(completer);
    await expectLater(
      runHttp<void>(client, 'GET', Uri.parse('http://127.0.0.1/'), const Duration(milliseconds: 10), (_) async {}),
      throwsA(isA<TimeoutException>()),
    );
    final req = _FakeRequest();
    completer.complete(req);
    await Future<void>.delayed(Duration.zero);
    expect(req.aborted, isTrue);

    final errors = <Object>[];
    await runZonedGuarded<Future<void>>(() async {
      final errCompleter = Completer<HttpClientRequest>();
      final errClient = _SlowOpenClient(errCompleter);
      await expectLater(
        runHttp<void>(errClient, 'GET', Uri.parse('http://127.0.0.1/'), const Duration(milliseconds: 10), (_) async {}),
        throwsA(isA<TimeoutException>()),
      );
      errCompleter.completeError(const SocketException('late'));
      await Future<void>.delayed(Duration.zero);
    }, (e, _) => errors.add(e));
    expect(errors, isEmpty);
  });

  test('Bridge exposes keyTime during onKey dispatch and clears it afterward', () async {
    final dir = await Directory.systemTemp.createTemp('oriel-bridge-key-');
    final sockPath = '${dir.path}/app.sock';
    final server = await ServerSocket.bind(InternetAddress(sockPath, type: InternetAddressType.unix), 0);
    final b = Bridge(path: sockPath, reconnectDelay: const Duration(milliseconds: 50));
    addTearDown(() async {
      b.close();
      await server.close();
      await dir.delete(recursive: true);
    });

    final seen = <(String, double?)>[];
    final done = Completer<void>();
    b.onKey = (key) {
      seen.add((key, b.keyTime));
      if (key == 'throw') throw StateError('boom');
      if (seen.length == 3 && !done.isCompleted) done.complete();
    };

    server.listen((client) async {
      client.write('${jsonEncode({'key': 'right', 't': 42.25})}\n');
      client.write('${jsonEncode({'key': 'throw', 't': 43.5})}\n');
      client.write('${jsonEncode({'key': 'left'})}\n');
      await client.flush();
    });

    b.connect();
    await done.future.timeout(const Duration(seconds: 3));
    expect(seen, [('right', 42.25), ('throw', 43.5), ('left', null)]);
    expect(b.keyTime, isNull);
  });

  test('parseHardwareDecoders returns null when no decoders are recognized and sorts recognized ones', () {
    expect(parseHardwareDecoders(const []), isNull);
    expect(parseHardwareDecoders(const ['future_vdec: 10bit', 'no_colon_line']), isNull);
    expect(
      parseHardwareDecoders(const ['hevc_fb: 10bit', 'av1_unsupport: 0', 'mpeg12: 8bit', 'h264: 8bit']),
      ['h264', 'hevc', 'mpeg1video', 'mpeg2video'],
    );
  });
}
