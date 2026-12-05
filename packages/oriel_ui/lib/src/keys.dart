// Remote keys, by the names in the add-on's KEYS table.

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';

import 'nav.dart';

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

/// A remote key from the add-on's KEYS table.
enum RemoteKey {
  left('left'),
  right('right'),
  up('up'),
  down('down'),
  select('select'),
  back('back'),
  info('info'),
  menu('menu'),
  playpause('playpause'),
  stop('stop'),
  next('next'),
  previous('previous'),
  fastforward('fastforward'),
  rewind('rewind'),
  pageup('pageup'),
  pagedown('pagedown'),
  digit0('0'),
  digit1('1'),
  digit2('2'),
  digit3('3'),
  digit4('4'),
  digit5('5'),
  digit6('6'),
  digit7('7'),
  digit8('8'),
  digit9('9');

  const RemoteKey(this.wire);
  final String wire;

  /// The digit character ('0'–'9'), or null for non-digit keys.
  String? get digit => wire.length == 1 ? wire : null;

  static final _byWire = {for (final k in values) k.wire: k};
  static RemoteKey? parse(String wire) => _byWire[wire];
}

/// Call [handler] with each recognized remote key. Returns a function that detaches it.
void Function() listenKeys(void Function(RemoteKey key) handler) {
  void listener(String raw) {
    final key = RemoteKey.parse(raw);
    if (key != null) handler(key);
  }

  bridge.onKey = listener;
  return () {
    if (identical(bridge.onKey, listener)) bridge.onKey = null;
  };
}

// Screens that read keys themselves, such as the PIN pad's digits. The
// latest matching hook sees a key first; returning true keeps it from the rest.
final _hooks = <({String? scope, bool Function(RemoteKey key) hook})>[];

void Function() onKey(bool Function(RemoteKey key) hook, {String? scope}) {
  final entry = (scope: scope, hook: hook);
  _hooks.add(entry);
  return () => _hooks.remove(entry);
}

bool hooked(RemoteKey key, [String? scope]) {
  final active = scope ?? nav.activeScope.value;
  for (final entry in _hooks.reversed.toList()) {
    if (entry.scope != null && entry.scope != active) continue;
    if (entry.hook(key)) return true;
  }
  return false;
}

/// Register a key handler while this widget is mounted. By default it only
/// receives keys when its enclosing [Scope] is active; set [anyScope] to
/// observe keys across every scope.
class KeyHandler extends StatefulWidget {
  const KeyHandler({super.key, required this.onKey, this.anyScope = false, this.child = const SizedBox.shrink()});
  final bool Function(RemoteKey key) onKey;
  final bool anyScope;
  final Widget child;

  @override
  State<KeyHandler> createState() => _KeyHandlerState();
}

class _KeyHandlerState extends State<KeyHandler> {
  void Function()? _remove;

  void _attach() {
    _remove?.call();
    _remove = onKey((k) => widget.onKey(k), scope: widget.anyScope ? null : Scope.of(context));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attach();
  }

  @override
  void didUpdateWidget(KeyHandler old) {
    super.didUpdateWidget(old);
    if (old.anyScope != widget.anyScope) _attach();
  }

  @override
  void dispose() {
    _remove?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
