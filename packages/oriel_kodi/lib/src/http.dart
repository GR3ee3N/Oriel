import 'dart:async';
import 'dart:io';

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

/// Run one HTTP request under a single [timeout], aborting the socket if it expires.
Future<T> runHttp<T>(
  HttpClient client,
  String method,
  Uri url,
  Duration timeout,
  Future<T> Function(HttpClientRequest req) run,
) async {
  HttpClientRequest? req;
  var timedOut = false;
  final timer = Timer(timeout, () {
    timedOut = true;
    req?.abort(TimeoutException(null, timeout));
  });
  try {
    final opening = client.openUrl(method, url);
    opening.then(
      (r) {
        if (timedOut) r.abort(TimeoutException(null, timeout));
      },
      onError: (_) {},
    );
    req = await opening.timeout(timeout);
    if (timedOut) {
      req.abort(TimeoutException(null, timeout));
      throw TimeoutException(null, timeout);
    }
    return await run(req);
  } on TimeoutException {
    req?.abort(TimeoutException(null, timeout));
    rethrow;
  } catch (_) {
    if (timedOut) throw TimeoutException(null, timeout);
    rethrow;
  } finally {
    timer.cancel();
  }
}
