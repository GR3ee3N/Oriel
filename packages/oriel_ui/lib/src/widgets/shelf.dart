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

class _ShelfState extends State<Shelf> {
  double offset = 0;
  final _keys = <GlobalKey>[];
  final _inner = GlobalKey();
  final _box = GlobalKey();

  @override
  void initState() {
    super.initState();
    nav.current.addListener(_follow);
  }

  @override
  void dispose() {
    nav.current.removeListener(_follow);
    super.dispose();
  }

  void _place(double px) {
    if (px == offset) return;
    setState(() => offset = px);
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
    if (e.scope != Scope.of(context)) return;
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
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: -offset),
                  duration: move,
                  curve: ease,
                  builder: (context, y, _) {
                    final top = -y - 22 - (widget.lead ?? 0);
                    return Transform.translate(
                      offset: Offset(0, y),
                      child: Padding(
                        key: _inner,
                        padding: EdgeInsets.only(top: widget.lead ?? 0),
                        child: _ShelfColumn(top: top, bottom: top + box.maxHeight, children: sections),
                      ),
                    );
                  },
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
  const _ShelfColumn({required this.top, required this.bottom, required super.children});
  final double top, bottom;

  @override
  _RenderShelfColumn createRenderObject(BuildContext context) => _RenderShelfColumn(top, bottom, Directionality.of(context));

  @override
  void updateRenderObject(BuildContext context, _RenderShelfColumn column) {
    column.textDirection = Directionality.of(context);
    column.setViewport(top, bottom);
  }
}

class _RenderShelfColumn extends RenderFlex {
  _RenderShelfColumn(this._top, this._bottom, TextDirection direction)
      : super(direction: Axis.vertical, mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, textDirection: direction);
  double _top, _bottom;

  void setViewport(double top, double bottom) {
    if (top == _top && bottom == _bottom) return;
    _top = top;
    _bottom = bottom;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    // A zoomed card and its focus ring can extend beyond the row's layout.
    const overhang = 32.0;
    var child = firstChild;
    while (child != null) {
      final data = child.parentData! as FlexParentData;
      final y = data.offset.dy;
      if (y > _bottom + overhang) break;
      if (y + child.size.height >= _top - overhang) context.paintChild(child, offset + data.offset);
      child = data.nextSibling;
    }
  }
}
