// Sections (rows) under a page's info, in a box clipped at its top: the
// section holding the focus moves up to the top line, the ones above it
// slide out of view, and focus above the shelf brings it back to the start.
//
// With [lead], the box starts that many pixels above the first section. A
// section that fits on screen where it is stays in place; others move up to
// the box's top line, over the page's info. [onScroll] reports how far the
// sections moved, so the page can move its info with them.

import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../frame.dart';
import '../nav.dart';
import '../theme.dart';

class Shelf extends StatefulWidget {
  const Shelf({super.key, this.inset = D.edge, this.lead, this.scroll, required this.children});

  /// Sections start this far into the box, leaving room for the focus ring.
  final double inset;
  final double? lead;
  final ValueNotifier<double>? scroll;
  final List<Widget> children;

  @override
  State<Shelf> createState() => _ShelfState();
}

class _Section extends InheritedWidget {
  const _Section({super.key, required this.shelf, required this.index, required super.child});
  final _ShelfState shelf;
  final int index;

  @override
  bool updateShouldNotify(_Section old) => old.index != index;
}

class _ShelfState extends State<Shelf> with SingleTickerProviderStateMixin {
  double offset = 0;
  double _from = 0, _to = 0;
  final _scrollY = ValueNotifier<double>(0);
  late final _controller = AnimationController(vsync: this);
  late final _curved = _controller.drive(CurveTween(curve: ease));
  final _column = GlobalKey();
  final _box = GlobalKey();

  String _scope = 'main';
  AppThemeData _theme = AppTheme.fallback;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTick);
    nav.current.addListener(_follow);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = Scope.of(context);
    _theme = AppTheme.of(context);
  }

  @override
  void didUpdateWidget(Shelf old) {
    super.didUpdateWidget(old);
    if (widget.scroll != old.scroll) {
      final target = widget.scroll;
      if (target != null) {
        scheduleMicrotask(() {
          if (mounted && identical(widget.scroll, target)) target.value = -_scrollY.value;
        });
      }
    }
    if (widget.children.isEmpty && offset != 0) {
      afterFrame(() {
        if (mounted && widget.children.isEmpty) _place(0);
      });
    } else if (old.lead != widget.lead || old.children.length != widget.children.length) {
      afterFrame(() {
        if (mounted) _follow();
      });
    }
  }

  @override
  void dispose() {
    nav.current.removeListener(_follow);
    _controller.removeListener(_onTick);
    _controller.dispose();
    _scrollY.dispose();
    super.dispose();
  }

  void _onTick() {
    final y = _from + (_to - _from) * _curved.value;
    _scrollY.value = y;
    widget.scroll?.value = -y;
  }

  void _place(double px) {
    if (px == offset) return;
    offset = px;
    final target = -px;
    final d = _theme.move;
    if (d == Duration.zero) {
      _controller.stop();
      _from = _to = target;
      _scrollY.value = target;
      widget.scroll?.value = px;
    } else {
      _from = _scrollY.value;
      _to = target;
      _controller
        ..duration = d
        ..forward(from: 0);
    }
  }

  void _follow() {
    final e = nav.current.value;
    if (e == null || !mounted || !e.connected) return;
    // The rail and layers over the page have scopes of their own; leave the rows where they are.
    if (e.scope != _scope) return;
    final section = e.context.getInheritedWidgetOfExactType<_Section>();
    if (section == null || section.shelf != this) return _place(0);
    final column = _column.currentContext?.findRenderObject();
    if (column is! _RenderShelfColumn) return;
    final bounds = column.sectionBounds(section.index);
    if (bounds == null) return;
    final (top, height) = bounds;
    final boxTop = switch (_box.currentContext?.findRenderObject()) {
      RenderBox b => onPage(b).dy,
      _ => 0.0,
    };
    // Sections end in 44px of spacing that may run off the bottom.
    final fits = boxTop + 22 + top + height - 44 <= 1080;
    _place(widget.lead != null && fits ? 0 : top);
  }

  @override
  Widget build(BuildContext context) {
    final sections = [
      for (final (i, c) in widget.children.indexed)
        _Section(
          key: c.key,
          shelf: this,
          index: i,
          child: Padding(padding: const EdgeInsets.only(bottom: 44), child: c),
        ),
    ];
    return ClipRect(
      key: _box,
      child: LayoutBuilder(
        builder: (_, box) => Stack(clipBehavior: Clip.none, children: [
          Positioned(
            left: widget.inset,
            right: 0,
            top: 22,
            child: ValueListenableBuilder<double>(
              valueListenable: _scrollY,
              builder: (_, y, child) => Transform.translate(offset: Offset(0, y), child: child),
              child: RepaintBoundary(
                child: Padding(
                  padding: EdgeInsets.only(top: widget.lead ?? 0),
                  child: _ShelfColumn(key: _column, scrollY: _scrollY, lead: widget.lead ?? 0, height: box.maxHeight, children: sections),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

// All sections have positions for directional focus, including the ones
// outside the clip. Only the rows crossing the viewport contribute paint.
class _ShelfColumn extends MultiChildRenderObjectWidget {
  const _ShelfColumn({super.key, required this.scrollY, required this.lead, required this.height, required super.children});
  final ValueNotifier<double> scrollY;
  final double lead, height;

  @override
  _RenderShelfColumn createRenderObject(BuildContext context) => _RenderShelfColumn(scrollY, lead, height, Directionality.of(context));

  @override
  void updateRenderObject(BuildContext context, _RenderShelfColumn column) {
    column.textDirection = Directionality.of(context);
    column.updateMetrics(scrollY, lead, height);
  }
}

class _RenderShelfColumn extends RenderFlex {
  _RenderShelfColumn(this._scrollY, this._lead, this._height, TextDirection direction)
      : super(direction: Axis.vertical, mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, textDirection: direction);

  ValueNotifier<double> _scrollY;
  double _lead, _height;
  // Indices of the first and last child painted on the last pass; only repaint
  // when a row actually enters or leaves the viewport.
  int _visFirst = -1, _visLast = -1;

  static const _overhang = 32.0;

  /// Top offset (including [lead]) and height of child [index], or null if not laid out.
  (double, double)? sectionBounds(int index) {
    if (!hasSize || index < 0) return null;
    var child = firstChild;
    var i = 0;
    while (child != null) {
      if (i == index) {
        if (!child.hasSize) return null;
        final data = child.parentData! as FlexParentData;
        return (data.offset.dy + _lead, child.size.height);
      }
      child = (child.parentData! as FlexParentData).nextSibling;
      i++;
    }
    return null;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _scrollY.addListener(_onScroll);
  }

  @override
  void detach() {
    _scrollY.removeListener(_onScroll);
    super.detach();
  }

  void updateMetrics(ValueNotifier<double> scrollY, double lead, double height) {
    if (!identical(_scrollY, scrollY)) {
      if (attached) _scrollY.removeListener(_onScroll);
      _scrollY = scrollY;
      if (attached) _scrollY.addListener(_onScroll);
    }
    if (lead != _lead || height != _height) {
      _lead = lead;
      _height = height;
      _visFirst = -1;
      markNeedsPaint();
    }
  }

  (int, int) _visibleRange() {
    final top = -_scrollY.value - 22 - _lead;
    final bottom = top + _height;
    var first = -1, last = -1, i = 0;
    var child = firstChild;
    while (child != null) {
      final data = child.parentData! as FlexParentData;
      final y = data.offset.dy;
      if (y > bottom + _overhang) break;
      if (y + child.size.height >= top - _overhang) {
        if (first < 0) first = i;
        last = i;
      }
      child = data.nextSibling;
      i++;
    }
    return (first, last);
  }

  void _onScroll() {
    if (!hasSize) return;
    final (first, last) = _visibleRange();
    if (first != _visFirst || last != _visLast) {
      markNeedsPaint();
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final top = -_scrollY.value - 22 - _lead;
    final bottom = top + _height;
    var first = -1, last = -1, i = 0;
    var child = firstChild;
    while (child != null) {
      final data = child.parentData! as FlexParentData;
      final y = data.offset.dy;
      if (y > bottom + _overhang) break;
      if (y + child.size.height >= top - _overhang) {
        if (first < 0) first = i;
        last = i;
        context.paintChild(child, offset + data.offset);
      }
      child = data.nextSibling;
      i++;
    }
    _visFirst = first;
    _visLast = last;
  }
}
