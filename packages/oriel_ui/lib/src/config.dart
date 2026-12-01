// What each app sets before it starts.

/// The app's name: on the splash, and sent to the server as the product.
String product = 'Oriel';

/// The app's version, shown in Settings.
String version = '';

/// The kind of media server the app plays from.
enum ServerKind { plex, jellyfin, silo }

ServerKind serverKind = ServerKind.plex;
