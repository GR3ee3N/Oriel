// App identity and startup configuration.

import 'package:oriel_media/oriel_media.dart';

/// The kind of media server the app plays from.
enum ServerKind { plex, jellyfin, silo }

/// The build's version from `-DORIEL_VERSION=...`, or `'dev'` for local builds.
const defaultAppVersion = String.fromEnvironment('ORIEL_VERSION', defaultValue: 'dev');

/// Opens the app's account; each app passes its backend's.
typedef AccountFactory = Future<Account> Function(String clientId);

Future<Account> _unconfiguredAccount(String clientId, AppConfig config) =>
    throw StateError('AppConfig.openAccount is not configured');

/// Immutable identity and backend factory for an Oriel app.
class AppConfig {
  const AppConfig({
    required this.product,
    required this.serverKind,
    this.openAccount = _unconfiguredAccount,
    this.version = defaultAppVersion,
  });

  /// The app's name: on the splash, in strings, and sent to the server as the product.
  final String product;

  /// The app's version, shown in Settings and sent to the server.
  final String version;

  /// The kind of media server the app plays from.
  final ServerKind serverKind;

  /// Opens the app's account for a persistent installation id.
  final Future<Account> Function(String clientId, AppConfig config) openAccount;
}

AppConfig _appConfig = const AppConfig(
  product: 'Oriel',
  serverKind: ServerKind.plex,
);

/// The active app configuration, set by `runOrielApp` or [configureApp].
AppConfig get appConfig => _appConfig;

/// Set the active app configuration.
void configureApp(AppConfig config) {
  _appConfig = config;
}
