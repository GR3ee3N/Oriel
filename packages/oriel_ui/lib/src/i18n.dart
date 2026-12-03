// Look up interface text. Only English exists; another language adds a
// table with the same keys and selects it in `_strings`.

import 'en.dart';

/// Interface language, sent to Plex so server-made titles such as
/// "Continue Watching" match the rest of the interface.
const language = 'en';

final _placeholder = RegExp(r'\{(\w+)\}');

Map<String, Object> get _strings => en;

String t(String key, [Map<String, Object> vars = const {}]) {
  final entry = _strings[key];
  if (entry == null) throw ArgumentError('no text for $key');
  final text = switch (entry) {
    String s => s,
    ({String one, String other}) p => (vars['n'] == 1) ? p.one : p.other,
    _ => throw ArgumentError(key),
  };
  if (!text.contains('{')) return text;
  return text.replaceAllMapped(_placeholder, (m) => '${vars[m[1]] ?? ''}');
}

/// Whether [key] has text, for server row ids such as 'hub.home.continue'.
bool hasText(String key) => _strings.containsKey(key);
