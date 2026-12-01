// Look up interface text. Only English exists; another language adds a
// table with the same keys and selects it in `_strings`.

import 'en.dart';

/// Interface language, sent to Plex so server-made titles such as
/// "Continue Watching" match the rest of the interface.
const language = 'en';

Map<String, Object> get _strings => en;

String t(String key, [Map<String, Object> vars = const {}]) {
  final entry = _strings[key];
  if (entry == null) throw ArgumentError('no text for $key');
  final text = switch (entry) {
    String s => s,
    ({String one, String other}) p => (vars['n'] == 1) ? p.one : p.other,
    _ => throw ArgumentError(key),
  };
  return text.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) => '${vars[m[1]] ?? ''}');
}

/// Whether [key] has text, for server row ids such as 'hub.home.continue'.
bool hasText(String key) => _strings.containsKey(key);
