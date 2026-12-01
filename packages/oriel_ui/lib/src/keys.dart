// Remote keys, by the names in the add-on's KEYS table.

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';

int _privateForms = 0;

/// Suppress input diagnostics for the lifetime of a password form or PIN pad.
mixin PrivateInput<T extends StatefulWidget> on State<T> {
  @override
  void initState() {
    super.initState();
    _privateForms++;
  }

  @override
  void dispose() {
    _privateForms--;
    super.dispose();
  }
}

void debugInput(String message) {
  if (_privateForms == 0) debug(message);
}

/// Call [handler] with each remote key's name. Call once.
void listenKeys(void Function(String action) handler) => bridge.onKey = handler;

bool isDigit(String a) => a.length == 1 && a.codeUnitAt(0) >= 0x30 && a.codeUnitAt(0) <= 0x39;

// Screens that read keys themselves, such as the PIN pad's digits. The
// latest hook sees a key first; returning true keeps it from the rest.
final _hooks = <bool Function(String action)>[];

void Function() onKey(bool Function(String action) hook) {
  _hooks.add(hook);
  return () => _hooks.remove(hook);
}

bool hooked(String action) {
  for (final h in _hooks.reversed.toList()) {
    if (h(action)) return true;
  }
  return false;
}
