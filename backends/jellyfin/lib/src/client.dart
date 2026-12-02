// Requests to a Jellyfin server. Requests name this installation in an
// `Authorization: MediaBrowser …` header, with the user's token once signed
// in. Image URLs the interface loads itself carry the token as `ApiKey`.
// Never log tokens: the output is shell.log.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

typedef Json = Map<String, dynamic>;
typedef Params = Map<String, Object?>;

/// The app's name and version, as servers list the device.
String product = 'Dormer';
String version = '0.0.0';
String _deviceId = '';

/// Set the installation's persistent device id from the store.
void setDeviceId(String id) => _deviceId = id;

String _quote(String v) => '"${v.replaceAll('"', '')}"';

/// The identity header, with [token] once a user is signed in.
String authorization([String? token]) {
  final fields = {'Client': product, 'Device': 'Kodi', 'DeviceId': _deviceId, 'Version': version, 'Token': ?token};
  return 'MediaBrowser ${fields.entries.map((e) => '${e.key}=${_quote(e.value)}').join(', ')}';
}

class JellyfinError extends ServerError {
  const JellyfinError(super.status, super.message);
}

final HttpClient _http = newHttpClient(userAgent: product);

Uri withParams(String url, Params params) {
  final u = Uri.parse(url);
  final query = Map<String, String>.of(u.queryParameters);
  params.forEach((k, v) {
    if (v != null) query[k] = '$v';
  });
  return u.replace(queryParameters: query.isEmpty ? null : query);
}

/// A request to [base]; JSON replies are decoded. Network failures throw
/// [Offline], HTTP errors [JellyfinError].
Future<dynamic> request(String base, String path,
    {String method = 'GET', String? token, Params params = const {}, Object? body, Duration timeout = const Duration(seconds: 15)}) async {
  final url = withParams(base + path, params);
  try {
    final text = await runHttp(_http, method, url, timeout, (req) async {
      req.headers
        ..set('Accept', 'application/json')
        ..set('Authorization', authorization(token));
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final r = await req.close();
      if (r.statusCode >= 400) {
        await r.drain<void>();
        throw JellyfinError(r.statusCode, '$method $path: HTTP ${r.statusCode}');
      }
      return r.transform(utf8.decoder).join();
    });
    return await decodeServerJson(text);
  } on JellyfinError {
    rethrow;
  } on TimeoutException {
    throw Offline('$method $path: no answer in ${timeout.inSeconds} s');
  } on SocketException catch (e) {
    throw Offline('$method $path: ${e.message}');
  } on HandshakeException catch (e) {
    throw Offline('$method $path: ${e.message}');
  } on HttpException catch (e) {
    throw Offline('$method $path: ${e.message}');
  }
}

/// A Jellyfin server with a signed-in user.
class Server {
  Server(this.address, this.id, this.name, this.userId, this.token);

  final String address, id, name, userId, token;

  /// Selects the local or remote playback quality preference.
  bool get local => isLocalHost(Uri.parse(address).host);

  /// This installation's device id, which names its conversions.
  String get deviceId => _deviceId;

  /// A URL the interface loads without headers, such as an image that needs the token.
  String url(String path, [Params params = const {}]) => withParams(address + path, {...params, 'ApiKey': token}).toString();

  Future<dynamic> get(String path, [Params params = const {}]) => request(address, path, token: token, params: params);

  Future<dynamic> send(String method, String path, {Object? body, Params params = const {}}) =>
      request(address, path, method: method, token: token, body: body, params: params);
}
