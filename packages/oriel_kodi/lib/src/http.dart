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

/// An HTTP client for media servers and their web services.
HttpClient newHttpClient() => HttpClient(context: securityContext())
  ..connectionTimeout = const Duration(seconds: 10)
  ..idleTimeout = const Duration(seconds: 30)
  ..userAgent = 'Oriel';
