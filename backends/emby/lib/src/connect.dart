// Emby Connect cloud service (connect.emby.media): PIN sign-in, linked server
// discovery, and direct server token exchange. Media always streams directly
// from the chosen Emby server, never through Emby Connect.

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'client.dart';

const defaultConnectUrl = 'https://connect.emby.media';

String _stripSlash(String url) => url.endsWith('/') ? url.substring(0, url.length - 1) : url;

String? _cleanUrl(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  return _stripSlash(trimmed);
}

class ConnectUser {
  const ConnectUser({required this.id, required this.name, this.photo});
  final String id;
  final String name;
  final String? photo;
}

class ConnectServer {
  const ConnectServer({
    required this.id,
    required this.name,
    required this.accessKey,
    this.localAddress,
    this.remoteAddress,
  });

  final String id;
  final String name;
  final String accessKey;
  final String? localAddress;
  final String? remoteAddress;
}

/// Client for Emby Connect PIN sign-in, server discovery, and exchange.
class ConnectClient {
  ConnectClient(this.client, {String baseUrl = defaultConnectUrl}) : baseUrl = _stripSlash(baseUrl);

  final ClientConfig client;
  final String baseUrl;

  String get _appHeader => '${client.product}/${client.version}';

  Future<dynamic> _send(
    String method,
    String path, {
    Params params = const {},
    Map<String, String>? form,
    String? connectToken,
    Duration timeout = const Duration(seconds: 15),
    Cancel? cancel,
  }) async {
    if (cancel?.cancelled == true) throw const HttpCancelledException();
    final url = withQueryParams('$baseUrl$path', params);
    final res = await sendHttp(
      client.http,
      method,
      url,
      headers: {
        'Accept': 'application/json',
        'X-Application': _appHeader,
        'X-Connect-UserToken': ?connectToken,
      },
      form: form,
      timeout: timeout,
      cancel: cancel?.whenCancelled,
      onOffline: (msg) => throw Offline(msg),
    );
    if (res.status >= 400) throw EmbyError(res.status, '$method $path: HTTP ${res.status}');
    return decodeServerJson(res.body, context: '$method $path');
  }

  /// Create a short-lived PIN for the user to approve at emby.media/pin.
  Future<({String pin, String deviceId})> createPin({Cancel? cancel}) async {
    final j = (await _send('POST', '/service/pin', form: {'deviceId': client.deviceId}, cancel: cancel)) as Map;
    final pin = j['Pin'] as String? ?? '';
    if (pin.isEmpty) throw const FormatException('Emby Connect returned an empty PIN');
    return (pin: pin, deviceId: j['DeviceId'] as String? ?? client.deviceId);
  }

  /// Check whether [pin] has been confirmed or expired.
  Future<({bool confirmed, bool expired})> pinStatus(String pin, String deviceId, {Cancel? cancel}) async {
    final j = (await _send('GET', '/service/pin', params: {'deviceId': deviceId, 'pin': pin}, cancel: cancel)) as Map;
    return (confirmed: j['IsConfirmed'] == true, expired: j['IsExpired'] == true);
  }

  /// Exchange a confirmed [pin] for an Emby Connect user id and token.
  Future<({String userId, String token})> authenticatePin(String pin, String deviceId, {Cancel? cancel}) async {
    final j = (await _send('POST', '/service/pin/authenticate', form: {'deviceId': deviceId, 'pin': pin}, cancel: cancel)) as Map;
    return (userId: '${j['UserId']}', token: j['AccessToken'] as String);
  }

  /// Fetch the Emby Connect user's profile; throws [EmbyError] 401 if invalid.
  Future<ConnectUser> user(String userId, String token) async {
    final j = (await _send('GET', '/service/user', params: {'id': userId}, connectToken: token)) as Map;
    final name = (j['DisplayName'] as String?)?.trim();
    final fallback = (j['Name'] as String?)?.trim();
    final photo = (j['ImageUrl'] as String?)?.trim();
    return ConnectUser(
      id: '${j['Id'] ?? userId}',
      name: (name != null && name.isNotEmpty) ? name : (fallback != null && fallback.isNotEmpty ? fallback : userId),
      photo: photo != null && photo.isNotEmpty ? photo : null,
    );
  }

  /// List Emby servers linked to [userId].
  Future<List<ConnectServer>> servers(String userId, String token) async {
    final list = (await _send('GET', '/service/servers', params: {'userId': userId}, connectToken: token)) as List? ?? const [];
    final out = <ConnectServer>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final id = raw['SystemId'] as String?;
      final key = raw['AccessKey'] as String?;
      if (id == null || id.isEmpty || key == null || key.isEmpty) continue;
      out.add(ConnectServer(
        id: id,
        name: (raw['Name'] as String?)?.trim().isNotEmpty == true ? (raw['Name'] as String).trim() : id,
        accessKey: key,
        localAddress: _cleanUrl(raw['LocalAddress']),
        remoteAddress: _cleanUrl(raw['Url']),
      ));
    }
    return out;
  }

  /// Reach [server] (preferring its local address over its remote address) and
  /// exchange its Emby Connect access key for a local server session.
  Future<Server> connectServer(ConnectServer server, String connectUserId) async {
    final local = server.localAddress, remote = server.remoteAddress;
    final found = await bestAddress(server.name, [
      if (local != null) (url: local, rank: 1, local: true),
      if (remote != null && remote != local) (url: remote, rank: 2, local: false),
    ], (a, cancel) async {
      final info = await client.request(a.url, '/System/Info/Public', timeout: const Duration(seconds: 5), cancel: cancel) as Map?;
      return info?['Id'] == server.id && !'${info?['ProductName']}'.contains('Jellyfin');
    }, debug: debug);

    final auth = (await client.request(
      found.url,
      '/Connect/Exchange',
      token: server.accessKey,
      params: {'format': 'json', 'ConnectUserId': connectUserId},
      headers: {'X-Emby-Token': server.accessKey},
    )) as Map;
    final localUserId = '${auth['LocalUserId'] ?? ''}';
    final accessToken = auth['AccessToken'] as String? ?? '';
    if (localUserId.isEmpty || accessToken.isEmpty) {
      throw const EmbyError(401, 'Connect/Exchange returned no local session');
    }
    return Server(found.url, server.id, server.name, localUserId, accessToken, client: client);
  }
}
