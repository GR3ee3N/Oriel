// Navigate by element position with remembered focus per scope. Left and right stay within the row; up and down
// go to the next row within the same area and keep to a column, or enter a
// group at its entry element. Focusable widgets register themselves; the
// focused one is drawn by its widget, independently of Flutter's own focus.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';

import 'keys.dart' show debugInput;

enum Direction { left, right, up, down }

class FocusOptions {
  const FocusOptions({
    this.scope,
    this.group,
    this.onSelect,
    this.onArrow,
    this.onPlay,
    this.onFocus,
    this.autofocus = false,
    this.initial = true,
    this.entry,
    this.area,
    this.label = '',
  });

  final String? scope;
  final String? group;
  final FutureOr<void> Function()? onSelect;

  /// Return true to consume an arrow without moving focus, such as during scrubbing.
  final bool Function(Direction d)? onArrow;
  final FutureOr<void> Function()? onPlay;
  final void Function()? onFocus;
  final bool autofocus;

  /// False keeps a control out of automatic initial focus; arrows still reach it.
  final bool initial;

  /// Target when entering the group from outside it; read when used.
  final bool Function()? entry;

  /// Up and down stay among elements of the same area, such as an on-screen
  /// keyboard beside its results; left and right cross areas.
  final String? area;

  /// Text for the log's `focus:` lines.
  final String label;
}

/// The 1920×1080 page. Positions are measured within it, so a transform
/// above it, such as the root's vertical flip, doesn't turn rows around.
final pageKey = GlobalKey();

RenderObject? get _page => pageKey.currentContext?.findRenderObject();

/// [box]'s top left corner on the page.
Offset onPage(RenderBox box) => box.localToGlobal(Offset.zero, ancestor: _page);

class FocusEntry {
  FocusEntry(this.options, this.context, this.scope);
  FocusOptions options;
  final BuildContext context;
  final String scope;
  final focused = ValueNotifier(false);
  // An initial fallback yields to an autofocus target that mounts later.
  bool implicit = false;

  bool get connected => context.mounted;

  Rect? get rect {
    if (!context.mounted) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final transform = box.getTransformTo(_page);
    return Rect.fromPoints(
      MatrixUtils.transformPoint(transform, Offset.zero),
      MatrixUtils.transformPoint(transform, box.size.bottomRight(Offset.zero)),
    );
  }
}

class _CurrentNotifier extends ValueNotifier<FocusEntry?> {
  _CurrentNotifier() : super(null);
  FocusEntry? _value;

  @override
  FocusEntry? get value => _value;

  @override
  set value(FocusEntry? next) {
    if (_value == next) return;
    _value = next;
    notifyListeners();
  }

  void clearSilently() {
    _value = null;
  }

  void notify() => notifyListeners();
}

class Nav {
  Nav._();
  static final instance = Nav._();

  final _entries = <String, Set<FocusEntry>>{};
  final Map<String, FocusEntry> _last = {};
  final _current = _CurrentNotifier();
  ValueListenable<FocusEntry?> get current => _current;
  final activeScope = ValueNotifier<String>('main');
  final _back = <String, List<void Function()>>{};
  final _layers = <({String scope, String base})>[];
  String _targetScope = 'main';
  bool _freshPending = false;
  bool _flushScheduled = false;
  bool _notifyNull = false;

  void _focus(FocusEntry? e) {
    if (e != null) _last[e.scope] = e;
    final prev = _current.value;
    if (prev == e) return;
    prev?.focused.value = false;
    e?.focused.value = true;
    _current.value = e;
    if (e != null) {
      debugInput('focus: ${e.options.label}');
      e.options.onFocus?.call();
    }
  }

  void _scheduleFlush() {
    if (_flushScheduled) return;
    _flushScheduled = true;
    scheduleMicrotask(_flush);
  }

  void _flush() {
    _flushScheduled = false;
    final target = _targetScope;
    final fresh = _freshPending;
    final notifyNull = _notifyNull;
    _freshPending = false;
    _notifyNull = false;
    if (activeScope.value != target || fresh) {
      if (fresh) _last.remove(target);
      activeScope.value = target;
      _restore(target);
      return;
    }
    final cur = _current.value;
    final wantAuto = cur != null && cur.implicit && _inScope(target).any((e) => e.options.autofocus);
    if (cur == null || wantAuto) {
      _restore(target);
    }
    if (_current.value == null && notifyNull) {
      _current.notify();
    }
  }

  bool hasTargets(String scope) => _entries.containsKey(scope);

  /// The topmost open layer anchored on [base], or null if none.
  String? topLayerFor(String base) {
    String? cur;
    for (final l in _layers) {
      if (l.base == (cur ?? base)) cur = l.scope;
    }
    return cur;
  }

  Iterable<FocusEntry> _inScope(String scope) => _entries[scope] ?? const <FocusEntry>{};

  void _restore(String scope, {bool manual = false}) {
    final remembered = _last[scope];
    if (remembered != null && !remembered.implicit) return _focus(remembered);
    final els = _inScope(scope).where((e) => manual || e.options.initial).toList();
    final auto = els.where((e) => e.options.autofocus).firstOrNull;
    final entry = els.where((e) => e.options.entry?.call() ?? false).firstOrNull;
    final pick = auto ?? entry ?? els.firstOrNull;
    pick?.implicit = auto == null && !manual;
    _focus(pick);
  }

  void register(FocusEntry e) {
    (_entries[e.scope] ??= {}).add(e);
    if (e.scope == _targetScope && (_current.value == null || (e.options.autofocus && _current.value!.implicit))) {
      _scheduleFlush();
    }
  }

  void unregister(FocusEntry e) {
    final entries = _entries[e.scope];
    if (entries != null) {
      entries.remove(e);
      if (entries.isEmpty) _entries.remove(e.scope);
    }
    if (_column?.e == e) _column = null;
    if (_last[e.scope] == e) _last.remove(e.scope);
    if (_current.value == e) {
      _current.clearSilently();
      _notifyNull = true;
      _scheduleFlush();
    }
    e.focused.dispose();
  }

  /// Push a modal/overlay focus scope onto the layer stack. Updates the stack
  /// synchronously and activates [scope] on the next microtask so mounting
  /// inside build/initState never notifies scope listeners mid-build.
  void pushScope(String scope) {
    _layers.removeWhere((l) => l.scope == scope);
    _layers.add((scope: scope, base: _targetScope));
    _targetScope = scope;
    _freshPending = true;
    _scheduleFlush();
  }

  /// Pop an overlay focus scope from the layer stack, returning focus to its
  /// base scope if [scope] is currently active.
  void popScope(String scope) {
    final i = _layers.indexWhere((l) => l.scope == scope);
    if (i < 0) return;
    final removed = _layers.removeAt(i);
    // A child layer can outlive the layer that opened it; re-anchor its base.
    for (var j = i; j < _layers.length; j++) {
      if (_layers[j].base == scope) {
        _layers[j] = (scope: _layers[j].scope, base: removed.base);
      }
    }
    if (_targetScope != scope) return;
    _targetScope = removed.base;
    _freshPending = false;
    _scheduleFlush();
  }

  /// Enter a focus scope immediately; [fresh] clears its remembered focus.
  void setScope(String scope, {bool fresh = false}) {
    _targetScope = scope;
    _freshPending = false;
    _notifyNull = false;
    if (fresh) _last.remove(scope);
    if (scope == activeScope.value && !fresh) return;
    activeScope.value = scope;
    _restore(scope);
  }

  /// Focus [e] as if it had just mounted with autofocus, such as a tile whose
  /// item arrived after its placeholder: only while focus was never chosen.
  void claimFocus(FocusEntry e) {
    if (current.value?.implicit == false) return;
    focusOn(e);
  }

  void focusOn(FocusEntry e) {
    if (e.scope != activeScope.value || !(_entries[e.scope]?.contains(e) ?? false)) return;
    e.implicit = false;
    _focus(e);
  }

  /// Focus [e] now if its scope is active, else make it the element its
  /// scope returns to, such as a page under the player.
  void focusLater(FocusEntry e) {
    if (e.scope == activeScope.value) return focusOn(e);
    if (!(_entries[e.scope]?.contains(e) ?? false)) return;
    e.implicit = false;
    _last[e.scope] = e;
  }

  FocusEntry? _entryOf(String group, String scope) =>
      _inScope(scope).where((e) => e.options.group == group && (e.options.entry?.call() ?? false)).firstOrNull;

  /// Focus a group's entry element; false when the group has none.
  bool focusGroup(String group) {
    final e = _entryOf(group, activeScope.value);
    if (e == null) return false;
    _column = null;
    focusOn(e);
    return true;
  }

  // The column a run of up and down moves keeps to, so passing through a
  // short row returns to the same column. It holds while the focused element
  // stays where it was when focused; a move sideways or a row scrolling resets it.
  ({FocusEntry e, double left, double x})? _column;

  bool move(Direction d) {
    final from = current.value;
    if (from == null || !from.connected) {
      _restore(activeScope.value, manual: true);
      return current.value != null;
    }
    if (from.options.onArrow?.call(d) ?? false) return true;
    final a = from.rect;
    if (a == null) return false;
    final upDown = d == Direction.up || d == Direction.down;
    final boxes = <(FocusEntry, Rect)>[];
    for (final e in _inScope(activeScope.value)) {
      if (e == from || (upDown && e.options.area != from.options.area)) continue;
      final r = e.rect;
      if (r != null && (r.width > 0 || r.height > 0)) boxes.add((e, r));
    }
    final col = _column;
    final x = upDown && col?.e == from && (col!.left - a.left).abs() < 1 ? col.x : a.center.dx;
    var best = upDown ? _vertical(a, boxes, d, x) : _sideways(a, boxes, d);
    if (best == null) return false;
    final picked = best;
    final group = best.options.group;
    if (group != null && group != from.options.group) best = _entryOf(group, best.scope) ?? best;
    // Measure before focusing: a row that scrolls to the focused element moves it.
    final r = best.rect;
    if (r == null) return false;
    _column = upDown ? (e: best, left: r.left, x: best == picked ? x : r.center.dx) : null;
    focusOn(best);
    return true;
  }

  /// Left and right: the nearest element sharing the row.
  FocusEntry? _sideways(Rect a, List<(FocusEntry, Rect)> boxes, Direction d) {
    FocusEntry? best;
    var bestScore = double.infinity;
    for (final (e, b) in boxes) {
      if (b.bottom <= a.top || b.top >= a.bottom) continue;
      final ahead = d == Direction.right ? b.left - a.right : a.left - b.right;
      if (ahead < -1) continue;
      final score = (ahead > 0 ? ahead : 0) + 2 * (b.center.dy - a.center.dy).abs();
      if (score < bestScore) {
        bestScore = score;
        best = e;
      }
    }
    return best;
  }

  /// Up and down: the next row, then the element in it closest to column x.
  /// A row is every element that overlaps the nearest one vertically.
  FocusEntry? _vertical(Rect a, List<(FocusEntry, Rect)> boxes, Direction d, double x) {
    double ahead(Rect b) => d == Direction.down ? b.top - a.bottom : a.top - b.bottom;
    final candidates = boxes.where((c) => ahead(c.$2) >= -1).toList();
    if (candidates.isEmpty) return null;
    final nearest = candidates.reduce((n, c) => ahead(c.$2) < ahead(n.$2) ? c : n);
    final row = candidates.where((c) => c.$2.top < nearest.$2.bottom && c.$2.bottom > nearest.$2.top).toList();
    double off(Rect r) => math.max(0.0, math.max(r.left - x, x - r.right));
    var best = row.first;
    for (final c in row) {
      final dd = off(c.$2) - off(best.$2);
      final diff = dd != 0 ? dd : (c.$2.center.dx - x).abs() - (best.$2.center.dx - x).abs();
      if (diff < 0) best = c;
    }
    return best.$1;
  }

  bool playFocused() {
    final e = _current.value;
    if (e == null || !e.connected) return false;
    final handler = e.options.onPlay;
    if (handler == null) return false;
    Future.sync(handler).catchError((Object e) => log('play: $e'));
    return true;
  }

  void select() {
    final e = _current.value;
    if (e == null || !e.connected) return;
    e.implicit = false;
    final handler = e.options.onSelect;
    if (handler == null) return;
    Future.sync(handler).catchError((Object e, StackTrace s) => log('select: $e\n$s'));
  }

  // Nested controls in the active scope get the first Back press.
  void Function() onBack(String scope, void Function() handler) {
    final handlers = _back.putIfAbsent(scope, () => []);
    handlers.add(handler);
    return () {
      handlers.remove(handler);
      if (handlers.isEmpty) _back.remove(scope);
    };
  }

  bool back() {
    final handler = _back[activeScope.value]?.lastOrNull;
    if (handler == null) return false;
    handler();
    return true;
  }
}

final nav = Nav.instance;

/// The focus scope new focusables join.
class Scope extends InheritedWidget {
  const Scope({super.key, required this.name, required super.child});
  final String name;

  static String of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<Scope>()?.name ?? 'main';

  @override
  bool updateShouldNotify(Scope old) => old.name != name;
}

/// A focus target. [builder] draws it focused or not; options can change
/// with each build.
class Focusable extends StatefulWidget {
  const Focusable({super.key, required this.options, required this.builder, this.onEntry});
  final FocusOptions options;
  final Widget Function(BuildContext context, bool focused) builder;

  /// Hands the entry to the parent, for focusOn & claimFocus.
  final void Function(FocusEntry entry)? onEntry;

  @override
  State<Focusable> createState() => _FocusableState();
}

class _FocusableState extends State<Focusable> {
  FocusEntry? _entry;

  void _onFocused() {
    if (mounted) setState(() {});
  }

  void _detach(FocusEntry entry) {
    entry.focused.removeListener(_onFocused);
    nav.unregister(entry);
  }

  void _updateEntry() {
    final scope = widget.options.scope ?? Scope.of(context);
    var entry = _entry;
    if (entry == null || entry.scope != scope) {
      if (entry != null) _detach(entry);
      _entry = entry = FocusEntry(widget.options, context, scope);
      entry.focused.addListener(_onFocused);
      nav.register(entry);
    } else {
      entry.options = widget.options;
    }
    widget.onEntry?.call(entry);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateEntry();
  }

  @override
  void didUpdateWidget(Focusable old) {
    super.didUpdateWidget(old);
    _updateEntry();
  }

  @override
  void dispose() {
    if (_entry != null) _detach(_entry!);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _entry!.focused.value);
}

/// Register a Back handler while this widget is mounted.
class BackHandler extends StatefulWidget {
  const BackHandler({super.key, required this.onBack, this.child = const SizedBox.shrink()});
  final void Function() onBack;
  final Widget child;

  @override
  State<BackHandler> createState() => _BackHandlerState();
}

class _BackHandlerState extends State<BackHandler> {
  void Function()? _remove;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _remove?.call();
    _remove = nav.onBack(Scope.of(context), () => widget.onBack());
  }

  @override
  void dispose() {
    _remove?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
