// Discover servers through plex.tv and probe their addresses at /identity in
// parallel. Addresses can include unreachable Docker bridges or subnets.
// Prefer local HTTP when allowed to reduce TLS work on the box, then local
// advertised connections, remote connections and Plex relay. Verify the
// machineIdentifier because a private address can reach a different server.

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

List<ServerAddress> _addresses(Resource resource) {
  final out = <ServerAddress>[];
  for (final c in resource.connections) {
    final uri = c['uri'] as String;
    if (c['relay'] == true) {
      out.add((url: uri, rank: 4, local: false));
    } else if (c['local'] != true) {
      out.add((url: uri, rank: 3, local: false));
    } else {
      if (!resource.httpsRequired && c['IPv6'] != true) out.add((url: 'http://${c['address']}:${c['port']}', rank: 1, local: true));
      out.add((url: uri, rank: 2, local: true));
    }
  }
  final seen = <String>{};
  return out.where((a) => seen.add(a.url)).toList();
}

/// Resolve the preferred reachable connection, or fail with Unreachable.
Future<Server> connect(ClientConfig client, Resource resource, String userToken) async {
  final token = resource.accessToken ?? userToken;
  final found = await bestAddress(resource.name, _addresses(resource), (a, cancel) async {
    final r = await client.request('${a.url}/identity', token: token, timeout: Duration(seconds: a.rank == 4 ? 10 : 5), cancel: cancel);
    return r?['MediaContainer']?['machineIdentifier'] == resource.clientIdentifier;
  }, debug: debug);
  return Server(resource.name, resource.clientIdentifier, found.url, token, found.local, client: client);
}
