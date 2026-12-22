// Requests to Tofa's cloud API (api.tofa.tv) and a Tofa media server
// (/api/v1). Requests carry a Bearer JWT and, once a profile is picked,
// X-Profile-Id and X-Profile-Token. Expired tokens refresh once and persist
// rotating refresh tokens immediately. Never log tokens: the output is app.log.

import 'dart:convert';
import 'dart:io';

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

typedef Params = Map<String, Object?>;

/// Default Tofa cloud base URL for OAuth device sign-in and server discovery.
const defaultCloudUrl = 'https://api.tofa.tv';

/// A Tofa HTTP error with its parsed machine error code (e.g. `authorization_pending`).
class TofaError extends ServerError {
  const TofaError(super.status, super.message, [this.code = '']);
  final String code;
}

class Credentials {
  const Credentials({required this.access, this.profile, this.profileToken});
  final String access;
  final String? profile;

  /// X-Profile-Token for a PIN-protected profile.
  final String? profileToken;
}

String _errorCode(String body) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is Map) {
      final err = decoded['error'] ?? decoded['code'] ?? decoded['type'];
      if (err is String) return err.split('/').last;
    }
  } catch (_) {}
  return '';
}

/// Identity and HTTP client shared by one Tofa account and its servers.
class ClientConfig {
  ClientConfig({
    this.deviceId = '',
    this.product = 'Lucarne',
    this.version = '0.0.0',
    this.cloudUrl = defaultCloudUrl,
    HttpClient? http,
  }) : _http = http;

  final String deviceId;
  final String product;
  final String version;
  final String cloudUrl;

  HttpClient? _http;
  HttpClient get http => _http ??= newHttpClient(userAgent: product);

  Map<String, String> headers(Credentials? auth) => {
        'Accept': 'application/json',
        'X-Tofa-Client': product,
        'X-Tofa-Client-Version': version,
        'X-Tofa-Platform': 'kodi',
        'X-Tofa-Device-Name': '$product on Kodi',
        if (auth != null) 'Authorization': 'Bearer ${auth.access}',
        'X-Profile-Id': ?auth?.profile,
        'X-Profile-Token': ?auth?.profileToken,
      };

  /// Request to a media server's `/api/v1` endpoint.
  Future<dynamic> request(
    String address,
    String path, {
    String method = 'GET',
    Params params = const {},
    Object? body,
    Credentials? auth,
    Duration timeout = const Duration(seconds: 15),
    Cancel? cancel,
    void Function(HttpHeaders headers)? onHeaders,
  }) =>
      _send(
        withQueryParams('$address/api/v1$path', params),
        method: method,
        body: body,
        headers: headers(auth),
        context: '$method $path',
        timeout: timeout,
        cancel: cancel,
        onHeaders: onHeaders,
      );

  /// Request to the Tofa cloud API (`api.tofa.tv`), with a JSON [body] or, as
  /// OAuth's `/device/token` takes, a [form].
  Future<dynamic> cloudRequest(
    String path, {
    String method = 'GET',
    Params params = const {},
    Object? body,
    Map<String, String>? form,
    String? bearer,
    Duration timeout = const Duration(seconds: 15),
    Cancel? cancel,
  }) =>
      _send(
        withQueryParams('${cloudUrl.replaceFirst(RegExp(r'/+$'), '')}$path', params),
        method: method,
        body: body,
        form: form,
        headers: {
          'Accept': 'application/json',
          'X-Tofa-Client': product,
          'X-Tofa-Client-Version': version,
          if (bearer != null) 'Authorization': 'Bearer $bearer',
        },
        context: '$method $path',
        timeout: timeout,
        cancel: cancel,
      );

  Future<dynamic> _send(
    Uri url, {
    required String method,
    Object? body,
    Map<String, String>? form,
    required Map<String, String> headers,
    required String context,
    required Duration timeout,
    Cancel? cancel,
    void Function(HttpHeaders headers)? onHeaders,
  }) async {
    if (cancel?.cancelled == true) throw const HttpCancelledException();
    final res = await sendHttp(
      http,
      method,
      url,
      headers: headers,
      jsonBody: body,
      form: form,
      readErrorBody: true,
      timeout: timeout,
      cancel: cancel?.whenCancelled,
      onOffline: (msg) => throw Offline(msg),
    );
    if (res.status >= 400) {
      final code = _errorCode(res.body);
      throw TofaError(res.status, '$context: HTTP ${res.status}${code.isEmpty ? '' : ' $code'}', code);
    }
    onHeaders?.call(res.headers);
    return decodeServerJson(res.body, context: context);
  }

  void dispose({bool force = false}) {
    _http?.close(force: force);
    _http = null;
  }
}

TokenPair _tokenPair(dynamic reply) {
  final pair = reply as Map;
  return (access: pair['access_token'] as String, refresh: pair['refresh_token'] as String);
}

/// Cloud-scoped tokens (15-minute access token + rotating refresh token) for
/// `GET /servers`, `GET /servers/{id}/connection-info` and `POST /servers/{id}/server-session`.
class CloudSession extends RenewableTokens {
  CloudSession(super.access, super.refresh, this._save, {ClientConfig? client}) : client = client ?? ClientConfig();

  final Future<void> Function(CloudSession) _save;
  final ClientConfig client;

  @override
  Future<void> save() => _save(this);

  Future<void> renew(String failed) => renewWith(failed, () async {
        debug('tofa: refreshing cloud access token');
        return _tokenPair(await client.cloudRequest('/auth/token/refresh', method: 'POST', body: {'refresh_token': refresh}));
      });

  Future<dynamic> call(String path, {String method = 'GET', Params params = const {}, Object? body, Cancel? cancel}) async {
    await ready();
    final used = access;
    try {
      return await client.cloudRequest(path, method: method, params: params, body: body, bearer: used, cancel: cancel);
    } on TofaError catch (e) {
      if (e.status != 401) rethrow;
      await renew(used);
      return client.cloudRequest(path, method: method, params: params, body: body, bearer: access, cancel: cancel);
    }
  }

  Future<dynamic> get(String path, [Params params = const {}]) => call(path, params: params);
}

/// Durable media-server-scoped token pair (30-day access + 90-day refresh).
class ServerSession extends RenewableTokens {
  ServerSession(this.serverId, super.access, super.refresh, this._cloud, this._save, {ClientConfig? client})
      : client = client ?? _cloud.client;

  final String serverId;
  final CloudSession _cloud;
  final Future<void> Function(ServerSession) _save;
  final ClientConfig client;

  @override
  Future<void> save() => _save(this);

  Future<void> renew(String failed) => renewWith(failed, () async {
        debug('tofa: refreshing server token for $serverId');
        try {
          return _tokenPair(await client.cloudRequest('/servers/$serverId/device-token/refresh', method: 'POST', body: {'refresh_token': refresh}));
        } on TofaError catch (e) {
          if (e.status != 400 && e.status != 401 && e.status != 403) rethrow;
          // Fall back to minting a fresh server session from the cloud login.
          return _tokenPair(await _cloud.call('/servers/$serverId/server-session', method: 'POST'));
        }
      });
}

/// A reachable Tofa media server acting as a signed-in user and optional profile.
class Server {
  Server(
    this.address,
    this.id,
    this.name,
    this.session, {
    required this.local,
    this.profile,
    String? profileToken,
    this.onProfileTokenRotated,
    ClientConfig? client,
    ReplyCache? cache,
  })  : _profileToken = profileToken,
        client = client ?? session.client,
        cache = cache ?? ReplyCache();

  final String address, id, name;
  final ServerSession session;
  final bool local;
  final String? profile;
  String? _profileToken;
  final Future<void> Function(String token)? onProfileTokenRotated;
  final ClientConfig client;
  final ReplyCache cache;

  String? get profileToken => _profileToken;
  Credentials get auth => Credentials(access: session.access, profile: profile, profileToken: _profileToken);
  Map<String, String> get mediaHeaders => client.headers(auth)..remove('Accept');

  late final media = MediaSource(address, mediaHeaders);

  /// Resolve a server-relative path or keep an absolute URL intact.
  String url(String path) => Uri.parse('$address/').resolve(path).toString();

  /// Only this server's origin may receive the server and profile credentials.
  bool sameOrigin(Uri uri) {
    final base = Uri.parse(address);
    return uri.scheme == base.scheme && uri.host == base.host && uri.port == base.port;
  }

  /// Convert a server URL to a root-relative path for the local media proxy.
  String proxyPath(String raw) {
    final u = Uri.tryParse(raw);
    if (u == null || !u.hasScheme) return raw.startsWith('/') ? raw : '/$raw';
    final base = Uri.parse(address);
    final prefix = base.path.endsWith('/') ? base.path.substring(0, base.path.length - 1) : base.path;
    var p = u.path;
    if (prefix.isNotEmpty && p.startsWith(prefix)) p = p.substring(prefix.length);
    if (!p.startsWith('/')) p = '/$p';
    return u.hasQuery ? '$p?${u.query}' : p;
  }

  void _absorbHeaders(HttpHeaders headers) {
    final rotated = headers.value('x-profile-token');
    if (rotated == null || rotated.isEmpty || rotated == _profileToken) return;
    _profileToken = rotated;
    media.updateHeaders(mediaHeaders).catchError((Object _) {});
    onProfileTokenRotated?.call(rotated).catchError((Object _) {});
  }

  Future<dynamic> call(
    String path, {
    String method = 'GET',
    Params params = const {},
    Object? body,
    bool absorbProfileToken = false,
    bool retryAuth = true,
  }) async {
    await session.ready();
    final used = auth;
    try {
      return await client.request(
        address,
        path,
        method: method,
        params: params,
        body: body,
        auth: used,
        onHeaders: absorbProfileToken ? _absorbHeaders : null,
      );
    } on TofaError catch (e) {
      // Do not refresh the server token when a locked profile needs or rejects a PIN.
      if (e.status != 401 || !retryAuth || e.code == 'profile_verification_required' || e.code == 'profile_pin_required') {
        rethrow;
      }
      await session.renew(used.access);
      return client.request(
        address,
        path,
        method: method,
        params: params,
        body: body,
        auth: auth,
        onHeaders: absorbProfileToken ? _absorbHeaders : null,
      );
    }
  }

  Future<dynamic> get(String path, [Params params = const {}]) => call(path, params: params);

  Future<dynamic> send(
    String method,
    String path, {
    Object? body,
    Params params = const {},
    bool absorbProfileToken = false,
    bool retryAuth = true,
  }) =>
      call(path, method: method, body: body, params: params, absorbProfileToken: absorbProfileToken, retryAuth: retryAuth);
}
