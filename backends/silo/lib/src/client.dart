// Requests to a Silo server's native API (/api/v2). Requests carry the
// login session's bearer token and, once a profile is picked, its id and
// PIN proof. An expired access token is refreshed once and the request sent
// again. Never log tokens: the output is shell.log.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

typedef Json = Map<String, dynamic>;
typedef Params = Map<String, Object?>;

/// The app's name and version, as the server lists the device.
String product = 'Cupola';
String version = '0.0.0';
String _deviceId = '';

/// Set the installation's persistent device id from the store.
void setDeviceId(String id) => _deviceId = id;

/// A Silo problem document's type name, such as `invalid_token`.
class SiloError extends ServerError {
  const SiloError(super.status, super.message, this.type);
  final String type;
}

class Credentials {
  const Credentials({required this.access, this.profile, this.profileToken});
  final String access;
  final String? profile;

  /// X-Profile-Token for a PIN-protected profile.
  final String? profileToken;
}

Map<String, String> _headers(Credentials? auth) => {
      'Accept': 'application/json',
      'X-Silo-Device-Id': _deviceId,
      'X-Silo-Device-Name': '$product on Kodi',
      'X-Silo-Device-Platform': 'kodi',
      'X-Silo-Client-Family': 'tv',
      if (auth != null) 'Authorization': 'Bearer ${auth.access}',
      'X-Profile-Id': ?auth?.profile,
      'X-Profile-Token': ?auth?.profileToken,
    };

final HttpClient _http = newHttpClient(userAgent: product);

/// One request to [address]; [path] is relative to /api/v2. List values
/// repeat their parameter. Network failures throw [Offline], HTTP errors
/// [SiloError].
Future<dynamic> request(String address, String path,
    {String method = 'GET', Params params = const {}, Object? body, Credentials? auth, Duration timeout = const Duration(seconds: 15), Cancel? cancel}) async {
  if (cancel?.cancelled == true) throw const HttpCancelledException();
  final query = <String, List<String>>{
    for (final e in params.entries)
      if (e.value != null) e.key: e.value is List ? [for (final v in e.value as List) '$v'] : ['${e.value}'],
  };
  final url = Uri.parse('$address/api/v2$path').replace(queryParameters: query.isEmpty ? null : query);
  try {
    final (status, text) = await runHttp(_http, method, url, timeout, (req) async {
      _headers(auth).forEach(req.headers.set);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final r = await req.close();
      return (r.statusCode, await r.transform(utf8.decoder).join());
    }, cancel: cancel?.whenCancelled);
    if (status >= 400) {
      var type = '';
      try {
        // Problem types are URLs ending in the name, such as …/problems/invalid_token.
        type = (((jsonDecode(text) as Map)['type'] as String?) ?? '').split('/').last;
      } catch (_) {
        // Not a problem document.
      }
      throw SiloError(status, '$method $path: HTTP $status${type.isEmpty ? '' : ' $type'}', type);
    }
    return await decodeServerJson(text);
  } on SiloError {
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

const _refreshable = ['invalid_token', 'session_expired', 'token_refresh_required'];

/// The account's tokens are shared by account requests and the selected profile.
class Login {
  Login(this.access, this.refresh, this._save);

  String access, refresh;
  final Future<void> Function(Login) _save;
  Future<void>? _refreshing;
  Server? mediaServer;
  bool _mediaChanged = false;

  Future<void> renew(String address, String failed) async {
    final running = _refreshing;
    if (running != null) return running;
    if (access != failed) return;
    try {
      await (_refreshing = _rotate(address));
    } finally {
      _refreshing = null;
    }
  }

  Future<void> _rotate(String address) async {
    final pair = await request(address, '/auth/refresh', method: 'POST', body: {'refresh_token': refresh}) as Map;
    access = pair['access_token'] as String;
    refresh = pair['refresh_token'] as String;
    _mediaChanged = true;
    await _save(this);
    await _syncMedia();
  }

  Future<void> ready() => _refreshing ?? _syncMedia();

  // A failed proxy update is retried on the next API request, before playback.
  Future<void> _syncMedia() async {
    if (!_mediaChanged) return;
    final server = mediaServer;
    final token = access;
    if (server != null) await server.media.updateHeaders(_headers(server.auth)..remove('Accept'));
    if (token == access) _mediaChanged = false;
  }
}

/// A Silo server with a signed-in account.
class Server {
  Server(this.address, this.id, this.name, this.login, {this.profile, this.profileToken});

  final String address, id, name;
  final Login login;
  final String? profile, profileToken;
  Credentials get auth => Credentials(access: login.access, profile: profile, profileToken: profileToken);

  late final media = MediaSource(address, _headers(auth)..remove('Accept'));

  /// Selects the local or remote playback quality preference.
  bool get local => isLocalHost(Uri.parse(address).host);

  /// A URL the interface loads itself, such as an image: artwork URLs carry
  /// their own authorization, and root-relative ones are on the server.
  String url(String path) => Uri.parse('$address/').resolve(path).toString();

  Future<dynamic> call(String path, {String method = 'GET', Params params = const {}, Object? body}) async {
    await login.ready();
    final used = auth;
    try {
      return await request(address, path, method: method, params: params, body: body, auth: used);
    } on SiloError catch (e) {
      if (e.status != 401 || !_refreshable.contains(e.type)) rethrow;
      await login.renew(address, used.access);
      return request(address, path, method: method, params: params, body: body, auth: auth);
    }
  }

  Future<dynamic> get(String path, [Params params = const {}]) => call(path, params: params);

  Future<dynamic> send(String method, String path, {Object? body, Params params = const {}}) => call(path, method: method, body: body, params: params);
}
