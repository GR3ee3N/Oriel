// Look up interface text. Only English exists; another language adds a
// table with the same keys and selects it in `_strings`.

import 'config.dart';
import 'en.dart';

final _placeholder = RegExp(r'\{(\w+)\}');

Map<String, Object> get _strings => en;

String? _configVar(String name) => switch (name) {
      'product' => appConfig.product,
      'media' => appConfig.serverKind.online ? appConfig.serverKind.name : 'the server',
      'mediaTitle' => appConfig.serverKind.online ? appConfig.serverKind.name : 'The server',
      'serverKind' => appConfig.serverKind.name,
      'serverPrefix' => appConfig.serverKind.online ? '${appConfig.serverKind.name} ' : '',
      'defaultPort' => appConfig.serverKind.port?.toString(),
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
