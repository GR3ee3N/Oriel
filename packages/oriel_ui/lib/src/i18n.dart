// Look up interface text. Only English exists; another language adds a
// table with the same keys and selects it in `_strings`.

import 'config.dart';
import 'en.dart';

/// Interface language, sent to Plex so server-made titles such as
/// "Continue Watching" match the rest of the interface.
const language = 'en';

final _placeholder = RegExp(r'\{(\w+)\}');

Map<String, Object> get _strings => en;

String? _configVar(String name) => switch (name) {
      'product' => appConfig.product,
      'media' => appConfig.serverKind == ServerKind.plex ? 'Plex' : 'the server',
      'mediaTitle' => appConfig.serverKind == ServerKind.plex ? 'Plex' : 'The server',
      'serverKind' => switch (appConfig.serverKind) { ServerKind.plex => 'Plex', ServerKind.jellyfin => 'Jellyfin', ServerKind.silo => 'Silo' },
      'serverPrefix' => appConfig.serverKind == ServerKind.plex ? 'Plex ' : '',
      'defaultPort' => appConfig.serverKind == ServerKind.silo ? '8090' : '8096',
      _ => null,
    };

String t(String key, [Map<String, Object> vars = const {}]) {
  final entry = _strings[key];
  if (entry == null) throw ArgumentError('no text for $key');
  final text = switch (entry) {
    String s => s,
    ({String one, String other}) p => (vars['n'] == 1) ? p.one : p.other,
    _ => throw ArgumentError(key),
  };
  if (!text.contains('{')) return text;
  return text.replaceAllMapped(_placeholder, (m) {
    final name = m[1]!;
    final value = vars[name] ?? _configVar(name);
    return value == null ? '' : '$value';
  });
}

/// Whether [key] has text, for server row ids such as 'hub.home.continue'.
bool hasText(String key) => _strings.containsKey(key);
