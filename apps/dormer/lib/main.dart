// Dormer, the Jellyfin app.

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_jellyfin/oriel_jellyfin.dart';
import 'package:oriel_ui/oriel_ui.dart';

const _version = String.fromEnvironment('ORIEL_VERSION', defaultValue: '0.1.0');

/// Image loads use the same certificates as the server's API.
class _Http extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => super.createHttpClient(context ?? securityContext())
    ..maxConnectionsPerHost = 6
    ..userAgent = httpUserAgent;
}

void main() {
  product = 'Dormer';
  httpUserAgent = product;
  HttpOverrides.global = _Http();
  WidgetsFlutterBinding.ensureInitialized();
  // Posters and stills at their shown size; backdrops are painted by the page itself.
  PaintingBinding.instance.imageCache
    ..maximumSize = 500
    ..maximumSizeBytes = 128 << 20;
  serverKind = ServerKind.jellyfin;
  version = _version;
  openAccount = (id) => jellyfinAccount(clientId: id, productName: product, appVersion: _version, text: t);
  runApp(const OrielApp());
}
