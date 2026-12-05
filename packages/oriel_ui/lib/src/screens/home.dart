// Home: the focused item's information over rows from the server.

import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../actions.dart';
import '../data.dart';
import '../format.dart';
import '../frame.dart';
import '../i18n.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/backdrop.dart';
import '../widgets/controls.dart';
import '../widgets/hero.dart';
import '../widgets/panel.dart';
import '../widgets/rail.dart';
import '../widgets/row.dart';
import '../widgets/shelf.dart';
import '../widgets/skeleton.dart';
import '../widgets/status.dart';
import '../widgets/text.dart';
import '../widgets/tile.dart';

const _playableHubs = {Kind.movie, Kind.show, Kind.episode, Kind.season, Kind.collection, null};

// Continue Watching and On Deck can contain the same item; deduplicate by id.
List<MediaRow> homeRows(List<MediaRow> hubs) {
  final rows = hubs.where((h) => h.items.isNotEmpty && _playableHubs.contains(h.type)).toList();
  final started = {...?rows.where((h) => h.id == 'home.continue').firstOrNull?.items.map((m) => m.id)};
  return [
    for (final h in rows)
      if (h.id == 'home.ondeck' && started.isNotEmpty) MediaRow(id: h.id, title: h.title, type: h.type, items: h.items.where((m) => !started.contains(m.id)).toList()) else h,
  ].where((h) => h.items.isNotEmpty).toList();
}

// Show "Still loading" with Try again after this long without Home data.
const _slow = Duration(seconds: 8);

// Home's place in this run of Oriel, for the profile and server it belongs
// to. Home rebuilt after visiting another root page returns to it; a fresh
// start or a profile picked in the picker focuses the first card.
({String owner, String hub, String key})? _anchor;
String _owner() => '${session.picks}/${session.user?.id}/${session.serverId}';

TileShape shapeOf(MediaRow hub) => hub.id.contains('continue') || hub.id == 'home.ondeck' || hub.type == Kind.episode ? TileShape.wide : TileShape.poster;

class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  List<MediaRow>? current;
  Object? error;
  bool slow = false, picking = false;
  Timer? _slowTimer;
  int _request = 0;
  late final hero = HeroModel((_) => markHomeReady());
  int rowCount = 2;
  int? tilesAhead = 2;
  bool fillPending = false;
  bool decided = false;
  ({String owner, String hub, String key})? first;

  @override
  void initState() {
    super.initState();
    dataVersion.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    dataVersion.removeListener(_load);
    _slowTimer?.cancel();
    hero.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final n = ++_request;
    setState(() {
      slow = false;
      error = null;
    });
    _slowTimer?.cancel();
    _slowTimer = Timer(_slow, () {
      if (mounted) setState(() => slow = true);
    });
    try {
      final hubs = await session.provider.home();
      if (n != _request || !mounted) return;
      final rows = homeRows(hubs);
      setState(() {
        current = rows;
        _start(rows);
      });
      _fillShelf(rows.length);
      // Release the splash when Home has no rows.
      if (rows.isEmpty) markHomeReady();
    } catch (e) {
      log('home: $e');
      if (n != _request || !mounted) return;
      setState(() => error = e);
      markHomeReady();
    } finally {
      if (n == _request && mounted) {
        _slowTimer?.cancel();
        setState(() => slow = false);
      }
    }
  }

  // Mount the first two rows a few tiles per frame while the splash runs.
  // Farther rows fill one per idle frame. Down can request its neighbour early.
  void _fillShelf(int total) {
    if (fillPending || total == 0) return;
    final ahead = tilesAhead;
    if (ahead != null) {
      // At 1920 px the widest window holds eight posters and two neighbours.
      fillPending = true;
      afterFrame(() {
        fillPending = false;
        if (!mounted) return;
        setState(() => tilesAhead = ahead >= 8 ? null : ahead + 2);
        _fillShelf(current?.length ?? 0);
      });
      return;
    }
    if (rowCount >= total) return;
    fillPending = true;
    afterFrame(() {
      SchedulerBinding.instance.scheduleTask(() {
        fillPending = false;
        if (!mounted) return;
        if (rowCount < total) {
          setState(() => rowCount++);
          _fillShelf(current?.length ?? 0);
        }
      }, Priority.idle);
    });
  }

  // The anchored item, if it's still on Home.
  ({String owner, String hub, String key})? _anchored(List<MediaRow> rows) {
    final a = _anchor;
    if (a == null || a.owner != _owner()) return null;
    return rows.any((h) => h.id == a.hub && h.items.any((m) => m.id == a.key)) ? a : null;
  }

  // Decided once, when the rows first render; later focus moves update the anchor.
  ({String owner, String hub, String key})? _start(List<MediaRow> rows) {
    if (!decided && rows.isNotEmpty) {
      first = _anchored(rows);
      final anchor = first;
      if (homeReady.value) {
        rowCount = rows.length;
        tilesAhead = null;
      } else if (anchor != null) {
        rowCount = rows.indexWhere((hub) => hub.id == anchor.hub) + 2;
      }
      decided = true;
    }
    return first;
  }

  @override
  Widget build(BuildContext context) {
    final rows = current ?? const <MediaRow>[];
    final start = first;
    final server = session.serverName ?? '';
    return Stack(children: [
      Positioned.fill(child: ListenableBuilder(listenable: hero, builder: (_, _) => Backdrop(art: hero.art, colors: hero.colors))),
      if (error != null && current == null)
        Positioned(
          left: D.rootX,
          top: 330,
          child: Message(icon: 'warning', title: t('error.server', {'server': server}), body: t('error.serverHint'), children: [
            Button(icon: 'restart', label: t('action.retry'), autofocus: true, onSelect: _load),
            if (session.servers.length > 1) Button(icon: 'server', label: t('action.switchServer'), onSelect: () => setState(() => picking = true)),
          ]),
        )
      else if (current == null) ...[
        const _HomeSkeleton(),
        if (slow)
          Positioned(
            left: D.rootX,
            top: 820,
            child: Message(icon: 'server', showIcon: false, title: t('error.slow', {'server': server}), children: [
              Button(icon: 'restart', label: t('action.retry'), autofocus: true, onSelect: _load),
            ]),
          ),
      ] else if (rows.isEmpty)
        Positioned(
          left: D.rootX,
          top: 330,
          child: Message(icon: 'home', title: t('home.empty'), children: [
            Button(icon: 'movie', label: t('home.browse'), autofocus: true, onSelect: openRail),
          ]),
        )
      else ...[
        Positioned(left: D.rootX, top: 96, width: 1300, height: 360, child: RepaintBoundary(child: HeroInfo(hero: hero))),
        Positioned(
          top: 452,
          left: 168,
          right: 0,
          bottom: 0,
          child: Shelf(
            inset: 24,
            children: [
              for (final (i, hub) in rows.take(rowCount).indexed)
                TileRow(
                  key: ValueKey(hub.id),
                  title: hubTitle(hub),
                  items: hub.items,
                  shape: shapeOf(hub),
                  tilesAhead: tilesAhead,
                  group: 'hub-${hub.id}',
                  autofocus: start == null && i == 0,
                  focusKey: start?.hub == hub.id ? start!.key : null,
                  onFocus: (item) {
                    if (i + 2 > rowCount && rowCount < rows.length) {
                      setState(() => rowCount = i + 2);
                      _fillShelf(rows.length);
                    }
                    _anchor = (owner: _owner(), hub: hub.id, key: item.id);
                    hero.show(item, neighbours(hub.items, item));
                  },
                  onSelect: open,
                ),
            ],
          ),
        ),
      ],
      const Positioned(right: D.safeX, top: 64, child: Clock()),
      const Positioned.fill(child: Rail()),
      if (picking) ServerPicker(onClose: () => setState(() => picking = false)),
    ]);
  }
}

/// Home's hero and first row while it loads.
class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton();

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned(
          left: D.rootX,
          top: 96,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
            Block(width: 520, height: 110, top: 60),
            Block(width: 560, height: 26, top: 30),
            Block(width: 820, height: 22, top: 22),
          ]),
        ),
        Positioned(
          left: D.rootX,
          top: 474,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(bottom: 20), child: OrielText(t('hub.home.continue'), style: inter(T.heading, weight: w650, height: 1.2))),
            const SkeletonCards(count: 4, width: 400, height: 225),
          ]),
        ),
      ]);
}
