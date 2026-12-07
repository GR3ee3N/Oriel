// Discover servers through plex.tv and probe their addresses at /identity in
// parallel. Addresses can include unreachable Docker bridges or subnets.
// Prefer local HTTP when allowed to reduce TLS work on the box, then local
// advertised connections, remote connections and Plex relay. Verify the
// machineIdentifier because a private address can reach a different server.

import 'dart:async';

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'client.dart';

/// Server resource from plex.tv's /api/v2/resources.
class Resource {
  Resource.fromJson(Map<String, dynamic> j)
      : name = j['name'] as String? ?? '',
        clientIdentifier = j['clientIdentifier'] as String,
        provides = j['provides'] as String? ?? '',
        owned = j['owned'] == true,
        sourceTitle = j['sourceTitle'] as String?,
        accessToken = j['accessToken'] as String?,
        httpsRequired = j['httpsRequired'] == true,
        connections = [for (final c in (j['connections'] as List? ?? const [])) c as Map<String, dynamic>];
  final String name, clientIdentifier, provides;
  final bool owned, httpsRequired;
  final String? sourceTitle, accessToken;
  final List<Map<String, dynamic>> connections;
}

Future<List<Resource>> servers(ClientConfig client, String token) async {
  // Retry transient failures after sign-in or profile changes.
  for (final wait in [2, 5, 0]) {
    try {
      final all = await client.plexTv('/api/v2/resources', token: token, params: {'includeHttps': 1, 'includeRelay': 1, 'includeIPv6': 1});
      return [
        for (final r in all as List)
          if (((r as Map)['provides'] as String? ?? '').split(',').contains('server')) Resource.fromJson(r.cast()),
      ];
    } catch (e) {
      final passing = e is Offline || (e is PlexError && (e.status == 429 || e.status >= 500));
      if (!passing || wait == 0) rethrow;
      log('discovery: $e; trying again in $wait s');
      await Future<void>.delayed(Duration(seconds: wait));
    }
  }
  throw StateError('unreachable');
}

typedef _Candidate = ({String uri, int rank});

List<_Candidate> _candidates(Resource resource) {
  final out = <_Candidate>[];
  for (final c in resource.connections) {
    final uri = c['uri'] as String;
    if (c['relay'] == true) {
      out.add((uri: uri, rank: 4));
    } else if (c['local'] != true) {
      out.add((uri: uri, rank: 3));
    } else {
      if (!resource.httpsRequired && c['IPv6'] != true) out.add((uri: 'http://${c['address']}:${c['port']}', rank: 1));
      out.add((uri: uri, rank: 2));
    }
  }
  final seen = <String>{};
  return out.where((c) => seen.add(c.uri)).toList()..sort((a, b) => a.rank - b.rank);
}

/// Resolve the preferred reachable connection, or fail with Unreachable.
Future<Server> connect(ClientConfig client, Resource resource, String userToken) {
  final token = resource.accessToken ?? userToken;
  final list = _candidates(resource);
  final done = Completer<Server>();
  final cancel = Cancel();
  final sw = debugEnabled ? (Stopwatch()..start()) : null;
  debug('discovery: probing ${list.length} candidate connections');
  final answered = List<_Candidate?>.filled(list.length, null);
  final settled = List<bool>.filled(list.length, false);
  void decide() {
    if (done.isCompleted) return;
    // Wait only for higher-priority probes; equal ranks can resolve immediately.
    var pending = 1 << 30;
    for (var i = 0; i < list.length; i++) {
      if (!settled[i] && list[i].rank < pending) pending = list[i].rank;
    }
    _Candidate? best;
    for (final c in answered) {
      if (c != null && (best == null || c.rank < best.rank)) best = c;
    }
    if (best != null && best.rank <= pending) {
      debug('discovery: chose rank ${best.rank} ${best.uri} in ${sw?.elapsedMilliseconds ?? 0} ms');
      done.complete(Server(resource.name, resource.clientIdentifier, best.uri, token, best.rank <= 2, client: client));
      cancel.cancel();
    } else if (pending == 1 << 30) {
      debug('discovery: ${resource.name}: none of ${list.length} connections answered in ${sw?.elapsedMilliseconds ?? 0} ms');
      done.completeError(Unreachable('${resource.name}: none of ${list.length} connections answered'));
      cancel.cancel();
    }
  }

  for (var i = 0; i < list.length; i++) {
    final c = list[i];
    client.request('${c.uri}/identity', token: token, timeout: Duration(seconds: c.rank == 4 ? 10 : 5), cancel: cancel).then((r) {
      if (r?['MediaContainer']?['machineIdentifier'] == resource.clientIdentifier) {
        answered[i] = c;
        debug('discovery: probe rank ${c.rank} ${c.uri} matched (${sw?.elapsedMilliseconds ?? 0} ms)');
      } else {
        debug('discovery: probe rank ${c.rank} ${c.uri} mismatched server (${sw?.elapsedMilliseconds ?? 0} ms)');
      }
    }, onError: (Object e) {
      if (e is! HttpCancelledException) {
        debug('discovery: probe rank ${c.rank} ${c.uri} failed (${sw?.elapsedMilliseconds ?? 0} ms)');
      }
    }).whenComplete(() {
      settled[i] = true;
      decide();
    });
  }
  if (list.isEmpty) decide();
  return done.future;
}
