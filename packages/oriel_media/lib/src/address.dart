// Choosing between the addresses a server may answer at.

import 'dart:async';

import 'account.dart' show Cancel;
import 'errors.dart';

/// An address to try; a lower [rank] is preferred, and [local] ones are on the
/// box's network.
typedef ServerAddress = ({String url, int rank, bool local});

/// The best of [addresses] where [answers] finds the server, checking them all
/// at once. An address wins as soon as nothing better is still being checked,
/// which cancels the checks left. Throws [Unreachable] when none answers; [name]
/// is the server's, for that and for [debug].
Future<ServerAddress> bestAddress(
  String name,
  List<ServerAddress> addresses,
  Future<bool> Function(ServerAddress address, Cancel cancel) answers, {
  void Function(String message)? debug,
}) {
  final done = Completer<ServerAddress>();
  final cancel = Cancel();
  final clock = Stopwatch()..start();
  // Whether each address answered; null while it is being checked.
  final results = List<bool?>.filled(addresses.length, null);

  void decide() {
    if (done.isCompleted) return;
    ServerAddress? best;
    int? pending;
    for (final (i, a) in addresses.indexed) {
      final answered = results[i];
      if (answered == null) {
        if (pending == null || a.rank < pending) pending = a.rank;
      } else if (answered && (best == null || a.rank < best.rank)) {
        best = a;
      }
    }
    if (best != null && (pending == null || best.rank <= pending)) {
      debug?.call('discovery: chose ${best.url} for $name in ${clock.elapsedMilliseconds} ms');
      done.complete(best);
    } else if (pending == null) {
      done.completeError(Unreachable('$name: none of ${addresses.length} addresses answered'));
    } else {
      return;
    }
    cancel.cancel();
  }

  debug?.call('discovery: checking ${addresses.length} addresses for $name');
  for (final (i, a) in addresses.indexed) {
    Future<bool>.sync(() => answers(a, cancel)).then((answered) {
      results[i] = answered;
      if (!cancel.cancelled) debug?.call('discovery: ${a.url} ${answered ? 'answered' : 'is another server'} (${clock.elapsedMilliseconds} ms)');
    }, onError: (Object e) {
      results[i] = false;
      if (!cancel.cancelled) debug?.call('discovery: ${a.url} failed (${clock.elapsedMilliseconds} ms): $e');
    }).whenComplete(decide);
  }
  if (addresses.isEmpty) decide();
  return done.future;
}
