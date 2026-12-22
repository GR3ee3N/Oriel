import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'log.dart';

/// CoreELEC keeps its CA bundle in one file, which Dart doesn't look for;
/// every HTTP client the app makes uses [securityContext].
const _bundles = ['/etc/ssl/cert.pem', '/etc/ssl/certs/ca-certificates.crt'];

SecurityContext? _context;

SecurityContext securityContext() {
  if (_context != null) return _context!;
  for (final path in _bundles) {
    if (File(path).existsSync()) {
      return _context = SecurityContext(withTrustedRoots: false)..setTrustedCertificates(path);
    }
  }
  return _context = SecurityContext.defaultContext;
}

/// Default User-Agent for [newHttpClient], set by each app at startup.
String httpUserAgent = 'Oriel';

/// An HTTP client for media servers and their web services.
HttpClient newHttpClient({String? userAgent}) => HttpClient(context: securityContext())
  ..connectionTimeout = const Duration(seconds: 10)
  ..idleTimeout = const Duration(seconds: 30)
  ..maxConnectionsPerHost = 6
  ..userAgent = userAgent ?? httpUserAgent;

/// Thrown by [runHttp] when its caller cancels the request.
class HttpCancelledException implements Exception {
  const HttpCancelledException();
  @override
  String toString() => 'HttpCancelledException';
}

/// Run one HTTP request under a single [timeout], aborting the socket if it
/// expires or [cancel] completes.
Future<T> runHttp<T>(
  HttpClient client,
  String method,
  Uri url,
  Duration timeout,
  Future<T> Function(HttpClientRequest req) run, {
  Future<void>? cancel,
}) async {
  HttpClientRequest? req;
  var done = false;
  var timedOut = false;
  var cancelled = false;
  final open = Completer<HttpClientRequest>();
  final timer = Timer(timeout, () {
    timedOut = true;
    req?.abort(TimeoutException(null, timeout));
    if (!open.isCompleted) open.completeError(TimeoutException(null, timeout));
  });
  cancel?.whenComplete(() {
    if (done) return;
    cancelled = true;
    req?.abort(const HttpCancelledException());
    if (!open.isCompleted) open.completeError(const HttpCancelledException());
  });
  try {
    client.openUrl(method, url).then(
      (r) {
        if (cancelled) {
          r.abort(const HttpCancelledException());
        } else if (done || timedOut) {
          r.abort(TimeoutException(null, timeout));
        } else if (!open.isCompleted) {
          open.complete(r);
        }
      },
      onError: (Object e, StackTrace s) {
        if (!open.isCompleted) open.completeError(e, s);
      },
    );
    req = await open.future;
    if (cancelled) {
      req.abort(const HttpCancelledException());
      throw const HttpCancelledException();
    }
    if (timedOut) {
      req.abort(TimeoutException(null, timeout));
      throw TimeoutException(null, timeout);
    }
    return await run(req);
  } on HttpCancelledException {
    req?.abort(const HttpCancelledException());
    rethrow;
  } on TimeoutException {
    req?.abort(TimeoutException(null, timeout));
    rethrow;
  } catch (_) {
    if (cancelled) throw const HttpCancelledException();
    if (timedOut) throw TimeoutException(null, timeout);
    rethrow;
  } finally {
    done = true;
    timer.cancel();
  }
}

/// Append non-null query [params] to [url]. List values repeat their key.
Uri withQueryParams(String url, Map<String, Object?> params) {
  final u = Uri.parse(url);
  if (params.isEmpty) return u;
  final query = <String, List<String>>{
    for (final e in u.queryParametersAll.entries) e.key: List.of(e.value),
  };
  params.forEach((k, v) {
    if (v == null) return;
    query[k] = v is List ? [for (final item in v) '$item'] : ['$v'];
  });
  return u.replace(queryParameters: query.isEmpty ? null : query);
}

/// A file's bytes; null when the server doesn't return it or can't be reached.
Future<Uint8List?> fetchBytes(
  HttpClient client,
  Uri url, {
  Map<String, String> headers = const {},
  Duration timeout = const Duration(seconds: 30),
}) async {
  try {
    return await runHttp(client, 'GET', url, timeout, (req) async {
      headers.forEach(req.headers.set);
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

/// Threshold at which an otherwise successful HTTP request is logged under
/// Settings Debug logging.
const _slowHttpMs = 2000;

/// Send an HTTP request with an optional [jsonBody] or [form] body, drain
/// unread/error bodies, and map transport failures through [onOffline].
Future<({int status, String body, HttpHeaders headers})> sendHttp(
  HttpClient client,
  String method,
  Uri url, {
  Map<String, String> headers = const {},
  Object? jsonBody,
  Map<String, String>? form,
  bool readBody = true,
  bool readErrorBody = false,
  Duration timeout = const Duration(seconds: 15),
  Future<void>? cancel,
  required Never Function(String message) onOffline,
}) async {
  final sw = debugEnabled ? (Stopwatch()..start()) : null;
  void logResponse(int status) {
    if (sw == null) return;
    final ms = sw.elapsedMilliseconds;
    if (status >= 400 || ms >= _slowHttpMs) {
      debug('http: $method ${url.path} -> $status ($ms ms)');
    } else {
      dev('http: $method ${url.path} -> $status ($ms ms)');
    }
  }

  try {
    return await runHttp(client, method, url, timeout, (req) async {
      headers.forEach(req.headers.set);
      if (jsonBody != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(jsonBody)));
      } else if (form != null) {
        req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
        req.add(utf8.encode(Uri(queryParameters: form).query));
      }
      final r = await req.close();
      final status = r.statusCode;
      final wantBody = status >= 400 ? readErrorBody : readBody;
      if (!wantBody) {
        await r.drain<void>();
        logResponse(status);
        return (status: status, body: '', headers: r.headers);
      }
      final body = await r.transform(utf8.decoder).join();
      logResponse(status);
      return (status: status, body: body, headers: r.headers);
    }, cancel: cancel);
  } on TimeoutException {
    if (sw != null) debug('http: $method ${url.path} -> timeout (${sw.elapsedMilliseconds} ms)');
    onOffline('$method ${url.path}: no answer in ${timeout.inSeconds} s');
  } on SocketException catch (e) {
    if (sw != null) debug('http: $method ${url.path} -> socket error (${sw.elapsedMilliseconds} ms): ${e.message}');
    onOffline('$method ${url.path}: ${e.message}');
  } on HandshakeException catch (e) {
    if (sw != null) debug('http: $method ${url.path} -> tls error (${sw.elapsedMilliseconds} ms): ${e.message}');
    onOffline('$method ${url.path}: ${e.message}');
  } on HttpException catch (e) {
    if (sw != null) debug('http: $method ${url.path} -> http error (${sw.elapsedMilliseconds} ms): ${e.message}');
    onOffline('$method ${url.path}: ${e.message}');
  }
}
