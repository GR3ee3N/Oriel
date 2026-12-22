// Discover Tofa servers through api.tofa.tv (`GET /servers` and
// `GET /servers/{id}/connection-info`) and probe candidates in parallel.
// Prefers LAN direct connections, then WAN direct, then the Tofa relay.

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'client.dart';

class ServerEntry {
  ServerEntry.fromJson(Json j)
      : id = j['id'] as String,
        name = j['name'] as String? ?? '',
        role = j['role'] as String? ?? '',
        online = j['online'] == true,
        connectUrl = j['connect_url'] as String?,
        localIp = (j['connection'] as Map?)?['local_ip'] as String?,
        port = jsonInt((j['connection'] as Map?)?['port']),
        publicIp = (j['connection'] as Map?)?['public_ip'] as String?;

  final String id;
  final String name;
  final String role;
  final bool online;
  final String? connectUrl;
  final String? localIp;
  final int? port;
  final String? publicIp;

  bool get owned => role == 'owner';
}

/// Owned and shared Tofa servers from `GET /servers`, retrying transient errors.
Future<List<ServerEntry>> listServers(CloudSession cloud) async {
  for (final wait in [2, 5, 0]) {
    try {
      final r = await cloud.get('/servers') as Map;
      return [for (final s in jsonList(r['items'])) ServerEntry.fromJson(s)];
    } catch (e) {
      final passing = e is Offline || (e is TofaError && (e.status == 429 || e.status >= 500));
      if (!passing || wait == 0) rethrow;
      log('discovery: $e; trying again in $wait s');
      await Future<void>.delayed(Duration(seconds: wait));
    }
  }
  throw StateError('unreachable');
}

String _trimSlash(String url) => url.replaceFirst(RegExp(r'/+$'), '');

List<ServerAddress> _addresses(ServerEntry entry, Map? connInfo) {
  final out = <ServerAddress>[];
  void add(String? raw, int rank, bool local) {
    if (raw == null || raw.isEmpty) return;
    final clean = _trimSlash(raw);
    if (clean.startsWith('http://') || clean.startsWith('https://')) {
      out.add((url: clean, rank: rank, local: local));
    }
  }

  for (final c in jsonList(connInfo?['candidates'])) {
    if (c['available'] == false) continue;
    final type = c['type'] as String? ?? '';
    final url = c['url'] as String?;
    switch (type) {
      case 'lan-direct':
        add(url, 1, true);
      case 'wan-direct':
        add(url, 3, false);
      case 'relay':
        add(url, 4, false);
      default:
        if (url != null) add(url, 3, isLocalHost(Uri.tryParse(url)?.host ?? ''));
    }
  }

  // Local IP from server metadata works over plain HTTP on LAN even when DNS
  // rebinding protection blocks the cloud-assigned HTTPS hostname.
  if (entry.localIp != null && entry.localIp!.isNotEmpty) {
    final port = entry.port ?? 33333;
    add('http://${entry.localIp}:$port', 2, true);
  }
  add(connInfo?['connect_url'] as String? ?? entry.connectUrl, 3, false);
  if (connInfo?['proxy_available'] != false) {
    add(connInfo?['proxy_url'] as String?, 4, false);
  }

  final seen = <String>{};
  return out.where((a) => seen.add(a.url)).toList();
}

/// Probe the server's candidate addresses in parallel and return a [Server]
/// bound to the highest-priority reachable address, or throw [Unreachable].
Future<Server> connect(CloudSession cloud, ServerEntry entry, ServerSession session) async {
  Map? info;
  try {
    info = await cloud.get('/servers/${entry.id}/connection-info') as Map?;
  } catch (e) {
    debug('discovery: connection-info for ${entry.name} failed: $e');
  }
  final found = await bestAddress(entry.name, _addresses(entry, info), (a, cancel) async {
    final r = await cloud.client.request(
      a.url,
      '/auth/status',
      timeout: Duration(seconds: a.rank >= 4 ? 10 : 5),
      cancel: cancel,
    );
    return r is Map && r['server_id'] == entry.id;
  }, debug: debug);
  return Server(found.url, entry.id, entry.name, session, local: found.local, client: cloud.client);
}
