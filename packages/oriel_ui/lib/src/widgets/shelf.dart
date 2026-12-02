// Sections (rows) under a page's info, in a box clipped at its top: the
// section holding the focus moves up to the top line, the ones above it
// slide out of view, and focus above the shelf brings it back to the start.
//
// With [lead], the box starts that many pixels above the first section. A
// section that fits on screen where it is stays in place; others move up to
// the box's top line, over the page's info. [onScroll] reports how far the
// sections moved, so the page can move its info with them.

import 'package:flutter/rendering.dart';

import '../ui.dart';

class Shelf extends StatefulWidget {
  const Shelf({super.key, this.top = 590, this.left = 0, this.inset = D.edge, this.lead, this.onScroll, required this.children});
  final double top, left;

  /// Sections start this far into the box, leaving room for the focus ring.
  final double inset;
  final double? lead;
  final void Function(double px)? onScroll;
  final List<Widget> children;

  @override
  State<Shelf> createState() => _ShelfState();
}

class _Section extends InheritedWidget {
  const _Section({required this.shelf, required this.index, required super.child});
  final _ShelfState shelf;
  final int index;

  @override
  bool updateShouldNotify(_Section old) => false;
}

class _ShelfState extends State<Shelf> with SingleTickerProviderStateMixin {
  double offset = 0;
  double _from = 0, _to = 0;
  final _scrollY = ValueNotifier<double>(0);
  late final _controller = AnimationController(vsync: this);
  late final _curved = _controller.drive(CurveTween(curve: ease));
  final _keys = <GlobalKey>[];
  final _inner = GlobalKey();
  final _box = GlobalKey();

  String _scope = 'main';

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
  }

  @override
  void dispose() {
    nav.current.removeListener(_follow);
    _controller.removeListener(_onTick);
    _controller.dispose();
    _scrollY.dispose();
    super.dispose();
  }

  void _onTick() => _scrollY.value = _from + (_to - _from) * _curved.value;

  void _place(double px) {
    if (px == offset) return;
    offset = px;
    final target = -px;
    if (move == Duration.zero) {
      _controller.stop();
      _from = _to = target;
      _scrollY.value = target;
    } else {
      _from = _scrollY.value;
      _to = target;
      _controller
        ..duration = move
        ..forward(from: 0);
    }
    widget.onScroll?.call(px);
  }

  double? _top(BuildContext? c, RenderBox origin) {
    final box = c?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero, ancestor: origin).dy;
  }

  void _follow() {
    final e = nav.current.value;
    if (e == null || !mounted || !e.connected) return;
    // The rail and layers over the page have scopes of their own; leave the rows where they are.
    if (e.scope != _scope) return;
    final section = e.context.getInheritedWidgetOfExactType<_Section>();
    if (section == null || section.shelf != this) return _place(0);
    final inner = _inner.currentContext?.findRenderObject();
    if (inner is! RenderBox) return;
    final key = _keys[section.index].currentContext;
    final top = _top(key, inner);
    final height = (key?.findRenderObject() as RenderBox?)?.size.height;
    if (top == null || height == null) return;
    final boxTop = switch (_box.currentContext?.findRenderObject()) {
      RenderBox b => onPage(b).dy,
      _ => widget.top,
    };
    // Sections end in 44px of spacing that may run off the bottom.
    final fits = boxTop + 22 + top + height - 44 <= 1080;
    _place(widget.lead != null && fits ? 0 : top);
  }

  @override
  Widget build(BuildContext context) {
    while (_keys.length < widget.children.length) {
      _keys.add(GlobalKey());
    }
    final sections = [
      for (final (i, c) in widget.children.indexed)
        _Section(
          shelf: this,
          index: i,
          child: Padding(key: _keys[i], padding: const EdgeInsets.only(bottom: 44), child: c),
        ),
    ];
    return Positioned(
      key: _box,
      left: widget.left,
      right: 0,
      top: widget.top,
      bottom: 0,
      child: RepaintBoundary(
        child: ClipRect(
          child: LayoutBuilder(
            builder: (_, box) => Stack(clipBehavior: Clip.none, children: [
              Positioned(
                left: widget.inset,
                right: 0,
                top: 22,
                child: ValueListenableBuilder<double>(
                  valueListenable: _scrollY,
                  builder: (_, y, child) => Transform.translate(offset: Offset(0, y), child: child),
                  child: Padding(
                    key: _inner,
                    padding: EdgeInsets.only(top: widget.lead ?? 0),
                    child: _ShelfColumn(scrollY: _scrollY, lead: widget.lead ?? 0, height: box.maxHeight, children: sections),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

// All sections have positions for directional focus, including the ones
// outside the clip. Only the rows crossing the viewport contribute paint.
class _ShelfColumn extends MultiChildRenderObjectWidget {
  const _ShelfColumn({required this.scrollY, required this.lead, required this.height, required super.children});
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
