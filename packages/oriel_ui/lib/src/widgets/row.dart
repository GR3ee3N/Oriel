// A row of tiles under a heading. Focus
// walks to the third tile, then the row moves under it, until the last tile
// is on the page. Up and Down enter the row at the tile focused last.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:oriel_media/oriel_media.dart';

import '../frame.dart';
import '../nav.dart';
import '../prefs.dart';
import '../theme.dart';
import 'image.dart';
import 'text.dart';
import 'tile.dart';

const _gap = 32.0;

/// The slot, counted from 0, that the focused tile stops at while the row
/// moves.
const _slot = 2;

/// Caption height under a tile: two lines and the gap between them.
double captionHeight(TileShape shape) => (shape == TileShape.poster ? T.caption * 1.3 : T.meta * 1.3) + 2 + T.caption * 1.35;

class TileRow extends StatefulWidget {
  const TileRow({
    super.key,
    this.title = '',
    required this.items,
    this.shape = TileShape.poster,
    required this.group,
    this.autofocus = false,
    this.focusKey,
    this.tilesAhead,
    this.enterKey,
    this.onFocus,
    required this.onSelect,
    this.lines,
    this.onArrow,
    this.onTileEntry,
  });

  final String title;

  /// Null while loading: placeholder tiles hold the row's place and take
  /// focus, and the same tiles show the items when they arrive.
  final List<Item>? items;
  final TileShape shape;

  /// Screen-unique key used to restore row focus.
  final String group;
  final bool autofocus;

  /// Initial tile id to focus and scroll into view.
  final String? focusKey;

  /// Limits how many tiles are built ahead of focus while Home opens.
  final int? tilesAhead;

  /// Tile id that Up and Down enter the row at until it has had the focus;
  /// the row stays where it is and takes no focus.
  final String? enterKey;
  final void Function(Item item)? onFocus;
  final void Function(Item item) onSelect;
  final (String, String)? Function(Item item)? lines;
  final bool Function(Direction d)? onArrow;

  /// Hands each tile's focus entry to the page, by item id.
  final void Function(String id, FocusEntry e)? onTileEntry;

  @override
  State<TileRow> createState() => _TileRowState();
}

class _TileRowState extends State<TileRow> {
  late int col = math.max(0, widget.items?.indexWhere((m) => m.id == widget.focusKey) ?? 0);
  bool visited = false;
  late bool waiting = widget.items == null;
  // The placeholder focused last, while the row waits for its items.
  int? placeholder;
  final entries = <int, FocusEntry>{};
  // Built tiles by index, with the item each shows: moving focus leaves the
  // other tiles as they are.
  final _cells = <int, (Item?, Widget)>{};
  Timer? _preload;

  double get step => tileSizes[widget.shape]!.width + _gap;
  int get _visible => (1920 / step).ceil();

  /// The first tile on the page, when [fit] tiles fit whole across it.
  int _first(int count, int fit) => (col - _slot).clamp(0, math.max(0, count - fit));

  @override
  void initState() {
    super.initState();
    prefs.spoilerVersion.addListener(_restyle);
  }

  @override
  void dispose() {
    prefs.spoilerVersion.removeListener(_restyle);
    _preload?.cancel();
    super.dispose();
  }

  void _restyle() => setState(_cells.clear);

  bool _isEntry(int i, Item? item) {
    final key = widget.enterKey;
    if (!visited && key != null && (widget.items?.any((m) => m.id == key) ?? false)) return item?.id == key;
    return i == col;
  }

  int? _indexOf(FocusEntry? e) {
    if (e == null) return null;
    for (final MapEntry(:key, :value) in entries.entries) {
      if (value == e) return key;
    }
    return null;
  }

  void _focused(int i, Item? item) {
    if (col != i || !visited) setState(() {
      col = i;
      visited = true;
    });
    placeholder = item == null ? i : null;
    final items = widget.items;
    if (item == null || items == null) return;
    widget.onFocus?.call(item);
    // Decode nearby images after scrolling settles to keep loading work out of the animation.
    _preload?.cancel();
    _preload = Timer(const Duration(milliseconds: 300), () {
      for (final m in items.skip(i + 1).take(6)) {
        final url = tileImageUrl(m, widget.shape);
        if (url != null) preload(url);
      }
    });
  }

  @override
  void didUpdateWidget(TileRow old) {
    super.didUpdateWidget(old);
    final items = widget.items;
    if (!identical(items, old.items) ||
        old.shape != widget.shape ||
        old.group != widget.group ||
        old.autofocus != widget.autofocus ||
        old.focusKey != widget.focusKey ||
        old.lines != widget.lines) {
      _cells.clear();
    }
    if (identical(items, old.items)) return;
    if (items == null) {
      waiting = true;
      col = 0;
      return;
    }
    final held = nav.current.value;
    col = items.isEmpty ? 0 : col.clamp(0, items.length - 1);
    if (!waiting) {
      // A reload can change the focused tile's item without moving focus;
      // report the new one so the page's information follows.
      final i = _indexOf(held);
      if (i != null && i < items.length) afterFrame(() => _focused(i, items[i]));
      return;
    }
    waiting = false;
    final at = held != null ? _indexOf(held) : placeholder;
    placeholder = null;
    afterFrame(() {
      if (!mounted || items.isEmpty) return;
      if (at != null) {
        final i = math.min(at, items.length - 1);
        final tile = entries[i];
        if (tile == held) {
          _focused(i, items[i]);
        } else if (tile != null) {
          nav.focusOn(tile);
        }
        return;
      }
      final i = items.indexWhere((m) => m.id == widget.focusKey);
      final tile = widget.focusKey != null ? entries[i] : null;
      if (tile == null) return;
      setState(() => col = i);
      nav.claimFocus(tile);
    });
  }

  @override
  Widget build(BuildContext context) {
    // The row reaches the page's right edge, so its width says how many
    // tiles fit whole.
    return LayoutBuilder(builder: (context, box) {
      final fit = box.maxWidth.isFinite ? ((box.maxWidth + _gap) / step).floor() : _visible - 1;
      return _row(fit);
    });
  }

  Widget _row(int fit) {
    final items = widget.items;
    final count = items?.length ?? _visible;
    final size = tileSizes[widget.shape]!;
    final first = _first(count, fit);
    // Build the tiles on screen and two either side; focus moves one at a time.
    final ahead = math.min(_visible + 2, widget.tilesAhead ?? count);
    final from = math.max(0, first - 2), to = math.min(count, col + ahead);
    final enter = widget.enterKey == null ? -1 : (items?.indexWhere((m) => m.id == widget.enterKey) ?? -1);
    entries.removeWhere((i, _) => (i < from || i >= to) && i != enter);
    _cells.removeWhere((i, _) => (i < from || i >= to) && i != enter);
    final indices = [for (var i = from; i < to; i++) i, if (enter >= 0 && (enter < from || enter >= to)) enter];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (widget.title.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: OrielText(widget.title, maxLines: 1, softWrap: false, overflow: TextOverflow.visible, style: inter(T.heading, weight: w650, height: 1.2, color: C.ink)),
        ),
      SizedBox(
        height: size.height + 16 + captionHeight(widget.shape),
        width: double.infinity,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: -first * step),
          duration: AppTheme.of(context).move,
          curve: ease,
          builder: (context, x, child) => Transform.translate(offset: Offset(x, 0), child: child),
          child: Stack(clipBehavior: Clip.none, children: [
            for (final i in indices) Positioned(key: ValueKey(i), left: i * step, top: 0, child: _cell(i, items?[i])),
          ]),
        ),
      ),
    ]);
  }

  Widget _cell(int i, Item? item) {
    final built = _cells[i];
    if (built != null && identical(built.$1, item)) return built.$2;
    final cell = RepaintBoundary(
      child: Tile(
        item: item,
        shape: widget.shape,
        group: widget.group,
        entry: () => _isEntry(i, item),
        autofocus: widget.focusKey != null ? item?.id == widget.focusKey : widget.autofocus && i == 0,
        lines: widget.lines,
        onArrow: (d) => widget.onArrow?.call(d) ?? false,
        onEntry: (e) {
          entries[i] = e;
          if (item != null) widget.onTileEntry?.call(item.id, e);
        },
        onFocus: () => _focused(i, item),
        onSelect: () {
          if (item != null) widget.onSelect(item);
        },
      ),
    );
    _cells[i] = (item, cell);
    return cell;
  }
}
