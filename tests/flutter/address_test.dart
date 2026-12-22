import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_media/oriel_media.dart';

const _lan = (url: 'lan', rank: 1, local: true);
const _wan = (url: 'wan', rank: 3, local: false);
const _wan2 = (url: 'wan2', rank: 3, local: false);
const _relay = (url: 'relay', rank: 4, local: false);

void main() {
  late Map<String, Completer<bool>> checks;
  late Cancel cancel;
  Future<ServerAddress> choose(List<ServerAddress> addresses) {
    checks = {for (final a in addresses) a.url: Completer()};
    return bestAddress('Home', addresses, (a, c) {
      cancel = c;
      return checks[a.url]!.future;
    });
  }

  test('waits for a better address, then cancels the checks left', () async {
    ServerAddress? chosen;
    final result = choose([_relay, _wan, _lan]).then((a) => chosen = a);
    checks['wan']!.complete(true);
    await pumpEventQueue();
    expect(chosen, isNull);
    expect(cancel.cancelled, isFalse);
    checks['lan']!.complete(true);
    expect(await result, _lan);
    expect(cancel.cancelled, isTrue);
    checks['relay']!.completeError(StateError('cancelled'));
    await pumpEventQueue();
  });

  test('falls back when better addresses fail or reach another server', () async {
    final result = choose([_lan, _wan, _relay]);
    checks['relay']!.complete(true);
    checks['lan']!.complete(false);
    checks['wan']!.completeError(const Offline('no route'));
    expect(await result, _relay);
  });

  test('takes the first answer among equals', () async {
    final result = choose([_wan, _wan2]);
    checks['wan2']!.complete(true);
    expect(await result, _wan2);
  });

  test('throws Unreachable when nothing answers or there is nothing to try', () async {
    final result = choose([_lan, _wan]);
    checks['lan']!.complete(false);
    checks['wan']!.complete(false);
    await expectLater(result, throwsA(isA<Unreachable>()));
    await expectLater(choose([]), throwsA(isA<Unreachable>()));
  });
}
