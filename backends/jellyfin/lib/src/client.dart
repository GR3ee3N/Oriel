// Requests to a Jellyfin server. Requests name this installation in an
// `Authorization: MediaBrowser …` header, with the user's token once signed
// in. Never log tokens: the output is shell.log.

import 'dart:async';
import 'dart:io';

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

typedef Params = Map<String, Object?>;

String _quote(String v) => '"${v.replaceAll('"', '')}"';

class JellyfinError extends ServerError {
  const JellyfinError(super.status, super.message);
}

/// Identity and HTTP client shared by one Jellyfin account and its servers.
class ClientConfig {
  ClientConfig({
    this.deviceId = '',
    this.product = 'Dormer',
    this.version = '0.0.0',
    HttpClient? http,
  }) : _http = http;

  final String deviceId;
  final String product;
  final String version;

  HttpClient? _http;
  HttpClient get http => _http ??= newHttpClient(userAgent: product);

  /// The identity header, with [token] once a user is signed in.
  String authorization([String? token]) {
    final fields = {'Client': product, 'Device': 'Kodi', 'DeviceId': deviceId, 'Version': version, 'Token': ?token};
    return 'MediaBrowser ${fields.entries.map((e) => '${e.key}=${_quote(e.value)}').join(', ')}';
  }

  /// A request to [base]; JSON replies are decoded. Network failures throw
  /// [Offline], HTTP errors [JellyfinError].
  Future<dynamic> request(
    String base,
    String path, {
    String method = 'GET',
    String? token,
    Params params = const {},
    Object? body,
    Duration timeout = const Duration(seconds: 15),
    Cancel? cancel,
  }) async {
    if (cancel?.cancelled == true) throw const HttpCancelledException();
    final url = withQueryParams(base + path, params);
    final res = await sendHttp(
      http,
      method,
      url,
      headers: {'Accept': 'application/json', 'Authorization': authorization(token)},
      jsonBody: body,
      timeout: timeout,
      cancel: cancel?.whenCancelled,
      onOffline: (msg) => throw Offline(msg),
    );
    if (res.status >= 400) throw JellyfinError(res.status, '$method $path: HTTP ${res.status}');
    return decodeServerJson(res.body, context: '$method $path');
  }

  void dispose({bool force = false}) {
    _http?.close(force: force);
    _http = null;
  }
}

/// A Jellyfin server with a signed-in user.
class Server {
  Server(this.address, this.id, this.name, this.userId, this.token, {ClientConfig? client, ReplyCache? cache})
      : client = client ?? ClientConfig(),
        cache = cache ?? ReplyCache();

  final String address, id, name, userId, token;
  final ClientConfig client;
  final ReplyCache cache;

  /// Selects the local or remote playback quality preference.
  bool get local => isLocalHost(Uri.parse(address).host);

  /// This installation's device id, which names its conversions.
  String get deviceId => client.deviceId;

  /// A server URL for endpoints authenticated with headers.
  String url(String path, [Params params = const {}]) => withQueryParams(address + path, params).toString();

  Future<dynamic> get(String path, [Params params = const {}]) => client.request(address, path, token: token, params: params);

  Future<dynamic> send(String method, String path, {Object? body, Params params = const {}}) =>
      client.request(address, path, method: method, token: token, body: body, params: params);
}
