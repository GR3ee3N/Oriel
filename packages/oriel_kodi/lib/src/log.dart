import 'dart:io';

/// Write a line to app.log, where the add-on adds the time and redacts tokens.
void log(String message) {
  // ignore: avoid_print
  print(message);
}

/// Whether [debug] lines reach app.log from the Debug logging setting.
bool debugLogging = false;
final bool _debugForced = Platform.environment['ORIEL_DEBUG_LOG'] == '1';

/// Whether [dev] lines reach app.log: ORIEL_DEV_LOG=1 in env.json,
/// used by active debugging, automated box tests and benchmarks.
bool devLogging = Platform.environment['ORIEL_DEV_LOG'] == '1';

/// Whether [debug] lines are currently active.
bool get debugEnabled => debugLogging || _debugForced || devLogging;

/// Log a diagnostic line while Debug logging, ORIEL_DEBUG_LOG=1 or ORIEL_DEV_LOG=1 is on.
void debug(String message) {
  if (debugEnabled) log(message);
}

/// Log a developer/automation line while ORIEL_DEV_LOG=1 is on.
void dev(String message) {
  if (devLogging) log(message);
}
