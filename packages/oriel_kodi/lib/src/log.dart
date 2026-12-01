import 'dart:io';

/// Write a line to shell.log, where the add-on adds the time. Never log tokens.
void log(String message) {
  // ignore: avoid_print
  print(message);
}

/// Whether [debug] lines reach shell.log: the Debug logging setting, or
/// ORIEL_DEBUG_LOG=1 in env.json.
bool debugLogging = false;
final bool _debugForced = Platform.environment['ORIEL_DEBUG_LOG'] == '1';

/// Log a line written for every key or focus move, while debug logging is on.
void debug(String message) {
  if (debugLogging || _debugForced) log(message);
}
