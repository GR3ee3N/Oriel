// A poster grid that loads pages as focus approaches them. Only the rows around the focused one are built;
// rows scroll to the grid's top edge. The focused row is built at once; other
// visible rows & placeholder updates are paced at _perFrame tiles per frame.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../data.dart';
import '../frame.dart';
import '../i18n.dart';
import '../nav.dart';
import '../prefs.dart';
import '../theme.dart';
import 'controls.dart';
import 'slide.dart';
import 'tile.dart';

const _cols = 6;
const _gap = 24.0;
// Poster, caption and row gap.
const _pitch = 436.0;
const _page = 72;
// Rows built above and below focus, so tiles load their posters in advance.
const _before = 2;
const _after = 3;
// Tiles built per frame outside the focused row & when upgrading placeholders.
const _perFrame = 3;

/// Imperative jump handle for a [Grid], used by the A–Z strip.
class GridController {
  void Function(int index)? _jump;

  /// Scroll to [index] and move focus to its tile once built.
  void jumpTo(int index) => _jump?.call(index);
}

class Grid extends StatefulWidget {
  const Grid({
    super.key,
    required this.load,
    required this.listKey,
    required this.onSelect,
    this.onTotal,
    this.onPending,
    this.controller,
    this.empty,
    this.dim,
    this.lines,
    this.showRating = false,
  });

  /// Load `size` items at offset `start`.
  final Future<Paged<Item>> Function(int start, int size) load;

  /// A new key reloads from the first page; the old items stay until it arrives.
  final String listKey;
  final void Function(Item item) onSelect;
  final void Function(int total)? onTotal;

  /// True while a new key's first page is loading.
  final void Function(bool pending)? onPending;
  final GridController? controller;

  /// Shown when the server returns no items.
  final Widget? empty;

  /// Dim an item's poster, e.g. a Watchlist title missing from the server.
  final bool Function(Item item)? dim;

  /// Caption override, as for Tile.
  final (String, String)? Function(Item item)? lines;

  /// Show ratings on tiles instead of the default subtitle.
  final bool showRating;

  @override
  State<Grid> createState() => _GridState();
}

class _GridState extends State<Grid> with SingleTickerProviderStateMixin {
  Map<int, Item> items = {};
  int? total;
  int row = 0, last = 0;
  bool failed = false;
  Set<int> pages = {};
  int generation = 0;
  // A new key's first page replaces the previous items in one step.
  bool replacing = false;
  bool _more = false;
  Timer? _settle;
  bool _defer = false;
  final _tiles = <int, FocusEntry>{};
  // Built tiles by index, with the item and dim state each shows: pacing
  // builds new tiles at _perFrame per frame while leaving built tiles alone.
  final _cells = <int, (Item?, bool, Widget)>{};
  AppThemeData _theme = AppTheme.fallback;
  late final _slide = SlideOffset(this);

  @override
  void initState() {
    super.initState();
    widget.controller?._jump = _jump;
    dataVersion.addListener(_refresh);
    prefs.spoilerVersion.addListener(_restyle);
    _loadPage(0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _theme = AppTheme.of(context);
  }

  void _restyle() => setState(_cells.clear);

  @override
  void didUpdateWidget(Grid old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      if (identical(old.controller?._jump, _jump)) old.controller?._jump = null;
      widget.controller?._jump = _jump;
    }
    if (old.listKey != widget.listKey || old.lines != widget.lines || old.showRating != widget.showRating) _cells.clear();
    if (old.listKey != widget.listKey) {
      final gen = ++generation;
      pages = {};
      failed = false;
      replacing = true;
      scheduleMicrotask(() {
        if (mounted && gen == generation && replacing) widget.onPending?.call(true);
      });
      _loadPage(0);
    }
  }

  @override
  void dispose() {
    if (identical(widget.controller?._jump, _jump)) widget.controller?._jump = null;
    _settle?.cancel();
    _slide.dispose();
    dataVersion.removeListener(_refresh);
    prefs.spoilerVersion.removeListener(_restyle);
    super.dispose();
  }

  void _loadPage(int page) {
    if (pages.contains(page)) return;
    pages.add(page);
    final gen = generation;
    widget.load(page * _page, _page).then((paged) {
      if (gen != generation || !mounted) return;
      final fresh = replacing;
      setState(() {
        if (fresh) {
          replacing = false;
          row = 0;
          items = {};
          _slide.jumpTo(0);
        }
        for (final (i, m) in paged.items.indexed) {
          items[page * _page + i] = m;
        }
        failed = false;
      });
      if (fresh) widget.onPending?.call(false);
      if (fresh || paged.total != total) {
        setState(() {
          total = paged.total;
          final end = paged.total > 0 ? paged.total - 1 : 0;
          last = last.clamp(0, end);
          row = row.clamp(0, end ~/ _cols);
          _slide.animateTo(-row * _pitch, _theme.move);
        });
        widget.onTotal?.call(paged.total);
      }
      _loadAround();
    }).catchError((Object e) {
      if (gen != generation || !mounted) return;
      log('grid: $e');
      pages.remove(page);
      final wasReplacing = replacing && page == 0;
      setState(() {
        if (wasReplacing) replacing = false;
        failed = true;
      });
      if (wasReplacing) widget.onPending?.call(false);
    });
  }

  // Load pages covering built rows and the next rows ahead.
  void _loadAround() {
    final n = total;
    if (n == null || replacing) return;
    final first = (row - _before).clamp(0, 1 << 30) * _cols;
    final last = (n - 1).clamp(0, (row + _after + 2) * _cols);
    for (var p = first ~/ _page; p <= last ~/ _page; p++) {
      _loadPage(p);
    }
  }

  // Reload watched state in place after playback; tiles stay, and so does focus.
  void _refresh() {
    generation++;
    pages = {};
    if (total == null || replacing) {
      _loadPage(0);
    } else {
      _loadAround();
    }
  }

  void _retry() {
    setState(() => failed = false);
    _refresh();
  }

  // Build the target's row, then focus its tile after the frame.
  void _jump(int index) {
    final n = total ?? 0;
    final at = index.clamp(0, (n - 1).clamp(0, 1 << 30));
    final targetRow = at ~/ _cols;
    setState(() => row = targetRow);
    _slide.animateTo(-row * _pitch, _theme.move);
    _loadAround();
    afterFrame(() {
      final e = _tiles[at];
      if (e != null && e.connected) nav.focusOn(e);
    });
  }

  @override
  Widget build(BuildContext context) {
    final n = total ?? 0;
    final from = (row - _before).clamp(0, 1 << 30) * _cols;
    final to = n.clamp(0, (row + _after + 1) * _cols);
    _tiles.removeWhere((i, _) => i < from || i >= to);
    _cells.removeWhere((i, _) => i < from || i >= to);
    bool isDim(Item? item) => item != null && (widget.dim?.call(item) ?? false);
    // Fast path when every visible tile is already built with its current item and dim state.
    var dirty = false;
    for (var i = from; i < to; i++) {
      final item = items[i];
      final built = _cells[i];
      if (built == null || !identical(built.$1, item) || built.$2 != isDim(item)) {
        dirty = true;
        break;
      }
    }
    final cells = <int, Widget>{};
    if (!dirty) {
      for (var i = from; i < to; i++) {
        cells[i] = _cells[i]!.$3;
      }
    } else {
      // Tiles in the focused row are always built immediately so focus lands
      // right away; all other tiles (neighbour rows, farther rows and
      // placeholder->item upgrades) pace at _perFrame per frame.
      final focusedRow = (row * _cols, (row + 1) * _cols);
      var budget = _perFrame;
      var waiting = false;
      // Nearest rows first, the row below before the row above.
      int rank(int i) {
        final d = i ~/ _cols - row;
        return (d > 0 ? 2 * d : 1 - 2 * d) * _cols + i % _cols;
      }

      for (final i in [for (var i = from; i < to; i++) i]..sort((a, b) => rank(a).compareTo(rank(b)))) {
        final item = items[i];
        final dimmed = isDim(item);
        final built = _cells[i];
        if (built != null && identical(built.$1, item) && built.$2 == dimmed) {
          cells[i] = built.$3;
        } else if (i >= focusedRow.$1 && i < focusedRow.$2) {
          cells[i] = _cell(i, item, dimmed);
          if (budget > 0) budget--;
        } else if (!_defer && budget > 0) {
          budget--;
          cells[i] = _cell(i, item, dimmed);
        } else {
          // Keep the tile it had until its turn.
          if (built != null) cells[i] = built.$3;
          waiting = true;
        }
      }
      if (waiting && !_defer) _later();
    }
    final w = tileSizes[TileShape.poster]!.width;
    return ClipRect(
      child: Stack(clipBehavior: Clip.none, children: [
        if (failed && items.isEmpty)
          Positioned(
            left: 24,
            top: 48,
            child: Message(icon: 'warning', title: t('error.page'), children: [
              Button(icon: 'restart', label: t('action.retry'), autofocus: true, onSelect: _retry),
            ]),
          ),
        if (total == 0 && !replacing && widget.empty != null) Positioned(left: 24, top: 48, child: widget.empty!),
        Positioned(
          left: 24,
          right: 0,
          top: 24,
          bottom: 0,
          child: ValueListenableBuilder<double>(
            valueListenable: _slide.notifier,
            builder: (_, y, child) => Transform.translate(offset: Offset(0, y), child: child),
            child: Stack(clipBehavior: Clip.none, children: [
              for (var i = from; i < to; i++)
                if (cells[i] case final cell?)
                  Positioned(
                    key: ValueKey(i),
                    left: (i % _cols) * (w + _gap),
                    top: (i ~/ _cols) * _pitch,
                    child: cell,
                  ),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _cell(int index, Item? item, bool dimmed) {
    final cell = RepaintBoundary(child: _tile(index, item, dimmed));
    _cells[index] = (item, dimmed, cell);
    return cell;
  }

  // Build the next tiles in the following frame.
  void _later() {
    if (_more) return;
    _more = true;
    afterFrame(() {
      _more = false;
      if (mounted) setState(() {});
    });
  }

  Widget _tile(int index, Item? item, bool dimmed) {
    return Tile(
      item: item,
      group: 'grid',
      // Arrows from outside the grid return to the tile focused last.
      entry: () => index == last,
      autofocus: index == 0,
      dim: dimmed,
      lines: widget.lines,
      showRating: widget.showRating,
      onEntry: (e) => _tiles[index] = e,
      onFocus: () {
        last = index;
        final r = index ~/ _cols;
        if (r != row) {
          // Prepare distant posters after a single slide. A held key needs the
          // next rows while the grid is still moving.
          final d = _theme.move;
          _defer = d > Duration.zero && !(_settle?.isActive ?? false);
          _settle?.cancel();
          _settle = Timer(d, () {
            if (_defer) setState(() => _defer = false);
          });
          setState(() => row = r);
          _slide.animateTo(-row * _pitch, _theme.move);
          _loadAround();
        }
        if (failed) _retry();
      },
      onSelect: () {
        if (item != null) widget.onSelect(item);
      },
    );
  }
}
