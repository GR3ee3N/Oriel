// Requests to plex.tv and Plex servers. X-Plex-* identity and tokens go in
// HTTP headers. Never log tokens: the output is shell.log.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

const plexTvBase = 'https://plex.tv';

class PlexError extends ServerError {
  const PlexError(super.status, super.message);
}

typedef Params = Map<String, Object?>;

Uri withParams(String url, Params params) {
  final u = Uri.parse(url);
  final query = Map<String, String>.of(u.queryParameters);
  params.forEach((k, v) {
    if (v != null) query[k] = '$v';
  });
  return u.replace(queryParameters: query.isEmpty ? null : query);
}

/// Identity and HTTP client shared by one Plex account and its servers.
class ClientConfig {
  ClientConfig({
    this.clientId = '',
    this.product = 'Oriel',
    this.version = '0.0.0',
    this.language = 'en',
    HttpClient? http,
  }) : _http = http;

  final String clientId;
  final String product;
  final String version;
  final String language;

  HttpClient? _http;
  HttpClient get http => _http ??= newHttpClient(userAgent: product);

  Map<String, String> identity([String? token]) => {
        'X-Plex-Product': product,
        'X-Plex-Version': version,
        'X-Plex-Client-Identifier': clientId,
        'X-Plex-Platform': 'CoreELEC',
        'X-Plex-Device': 'CoreELEC',
        'X-Plex-Device-Name': 'Oriel',
        'X-Plex-Language': language,
        'X-Plex-Token': ?token,
      };

  /// A plex.tv or server request; JSON replies are decoded. Network failures
  /// throw [Offline], HTTP errors [PlexError].
  Future<dynamic> request(
    String url, {
    String method = 'GET',
    String? token,
    Params params = const {},
    Duration timeout = const Duration(seconds: 15),
    bool body = true,
    Cancel? cancel,
  }) async {
    if (cancel?.cancelled == true) throw const HttpCancelledException();
    final full = withParams(url, params);
    final path = Uri.parse(url).path;
    try {
      final text = await runHttp(http, method, full, timeout, (req) async {
        req.headers.set('Accept', 'application/json');
        identity(token).forEach(req.headers.set);
        final r = await req.close();
        if (r.statusCode >= 400) {
          await r.drain<void>();
          throw PlexError(r.statusCode, '$method $path: HTTP ${r.statusCode}');
        }
        if (!body) {
          await r.drain<void>();
          return null;
        }
        return r.transform(utf8.decoder).join();
      }, cancel: cancel?.whenCancelled);
      return text == null ? null : await decodeServerJson(text);
    } on PlexError {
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

  /// Raw bytes of a server file, such as BIF scrub previews.
  Future<Uint8List?> bytes(Uri url, {Map<String, String>? headers, Duration timeout = const Duration(seconds: 30)}) async {
    try {
      return await runHttp(http, 'GET', url, timeout, (req) async {
        headers?.forEach(req.headers.set);
        final r = await req.close();
        if (r.statusCode != 200) {
          await r.drain<void>();
          return null;
        }
        final out = BytesBuilder(copy: false);
        await for (final chunk in r) {
          out.add(chunk);
        }
        return out.takeBytes();
      });
    } on IOException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  Future<dynamic> plexTv(String path, {String method = 'GET', String? token, Params params = const {}, Cancel? cancel}) =>
      request(plexTvBase + path, method: method, token: token, params: params, cancel: cancel);

  void dispose({bool force = false}) {
    _http?.close(force: force);
    _http = null;
  }
}

/// Plex server at the highest-priority reachable connection from discovery.
class Server {
  Server(this.name, this.id, this.uri, this.token, this.local, {ClientConfig? client, ReplyCache? cache})
      : client = client ?? ClientConfig(),
        cache = cache ?? ReplyCache();

  final String name;
  final String id;
  final String uri;
  final String token;

  /// Selects the local or remote playback quality preference.
  final bool local;

  final ClientConfig client;
  final ReplyCache cache;

  /// The reply's MediaContainer.
  Future<Map<String, dynamic>> get(String path, [Params params = const {}, String method = 'GET']) async {
    final body = await client.request(uri + path, token: token, params: params, method: method);
    return body?['MediaContainer'] as Map<String, dynamic>? ?? const {};
  }

  /// Check HTTP success without reading the reply, for commands such as
  /// timeline reports, watched-state updates and track selection.
  Future<void> call(String path, [Params params = const {}, String method = 'GET']) =>
      client.request(uri + path, token: token, params: params, method: method, timeout: const Duration(seconds: 10), body: false);

  /// A server URL for endpoints authenticated with headers.
  String url(String path, [Params params = const {}]) => withParams(uri + path, params).toString();
}

/// Request a Plex thumbnail or artwork key transcoded to w×h pixels.
ImageSource imageSource(Server server, ArtRef ref, int w, int h, {bool blur = false}) => UrlImage(
      server.url('/photo/:/transcode', {'url': ref.path, 'width': w, 'height': h, 'minSize': 1, 'upscale': 1, if (blur) 'blur': 16}),
      headers: {'X-Plex-Token': server.token},
    );

/// Fit a clearLogo inside w×h pixels as a transparent PNG.
ImageSource logoSource(Server server, ArtRef ref, int w, int h) => UrlImage(
      server.url('/photo/:/transcode', {'url': ref.path, 'width': w, 'height': h, 'format': 'png'}),
      headers: {'X-Plex-Token': server.token},
    );
