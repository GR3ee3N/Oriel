import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_media/oriel_media.dart';

class _Tokens extends RenewableTokens {
  _Tokens() : super('old', 'r1');
  final saved = <String>[];

  @override
  Future<void> save() async => saved.add('$access/$refresh');
}

void main() {
  test('requests that fail together renew the sign-in once', () async {
    final tokens = _Tokens();
    final reply = Completer<TokenPair>();
    var exchanges = 0;
    Future<TokenPair> exchange() {
      exchanges++;
      return reply.future;
    }

    final failed = [for (var i = 0; i < 3; i++) tokens.renewWith('old', exchange)];
    var ready = false;
    final next = tokens.ready().then((_) => ready = true);
    await pumpEventQueue();
    expect(ready, isFalse, reason: 'a new request waits for the renewal');
    reply.complete((access: 'new', refresh: 'r2'));
    await Future.wait([...failed, next]);
    // A request sent before the renewal can fail after it.
    await tokens.renewWith('old', exchange);
    expect(exchanges, 1);
    expect(tokens.saved, ['new/r2']);
  });

  test('a failed renewal keeps the tokens and the next one tries again', () async {
    final tokens = _Tokens();
    await expectLater(tokens.renewWith('old', () async => throw StateError('offline')), throwsStateError);
    expect((tokens.access, tokens.refresh), ('old', 'r1'));
    await tokens.renewWith('old', () async => (access: 'new', refresh: 'r2'));
    expect(tokens.access, 'new');
  });

  test("a failed update of Kodi's media requests is retried by the next request", () async {
    final tokens = _Tokens();
    final sent = <String>[];
    var fail = true;
    tokens.updateMedia = () async {
      if (fail) throw StateError('proxy unavailable');
      sent.add(tokens.access);
    };
    await expectLater(tokens.renewWith('old', () async => (access: 'new', refresh: 'r2')), throwsStateError);
    fail = false;
    await tokens.ready();
    await tokens.ready();
    expect(sent, ['new']);
  });
}
