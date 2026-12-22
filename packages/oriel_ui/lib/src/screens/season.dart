// A season's episodes: tabs for the
// show's seasons, the shown episode's details, a strip of stills, buttons
// for the shown episode and its show, and the show's cast below. The
// details start at [_top]: under the tabs, or at the top with one season.
// The strip, buttons and cast follow at fixed distances and move up
// together when the cast has the focus.

import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:oriel_media/oriel_media.dart';

import '../actions.dart';
import '../data.dart';
import '../format.dart';
import '../frame.dart';
import '../i18n.dart';
import '../nav.dart';
import '../player/playback.dart';
import '../router.dart';
import '../session.dart';
import '../spoilers.dart';
import '../theme.dart';
import '../widgets/backdrop.dart';
import '../widgets/controls.dart';
import '../widgets/icon.dart';
import '../widgets/image.dart';
import '../widgets/info.dart';
import '../widgets/item_actions.dart';
import '../widgets/load.dart';
import '../widgets/people.dart';
import '../widgets/skeleton.dart';
import '../widgets/status.dart';
import '../widgets/text.dart';
import '../widgets/tile.dart';
import 'details.dart';

// Stills are 400px wide with 32px between them. Four fit across the page.
const _step = 432.0;
const _visible = 4;
// Focus walks to the third still, then the strip moves under it.
const _slot = 2;
// The strip sits 370px under the details; with focus on the cast it moves
// up to y=182, and the buttons and cast with it.
const _strip = 370.0;
const _scrolledTop = 182.0;
// Details and buttons follow focus once it settles, as the hero does.
const _settle = Duration(milliseconds: 300);

enum _Zone { tabs, strip, actions, cast }

const _zones = {'tabs': _Zone.tabs, 'episodes': _Zone.strip, 'ep-actions': _Zone.actions, 'cast': _Zone.cast};

class Season extends StatefulWidget {
  const Season({super.key, required this.show, required this.season, this.episode});
  final String show, season;
  final String? episode;

  @override
  State<Season> createState() => _SeasonState();
}

class _SeasonState extends State<Season> {
  late final show = loadItem(widget.show, logo: true);
  late final seasons = Load<List<Item>>(() => session.provider.children(widget.show));
  late String season = widget.season;
  late Load<({String season, List<Item> list})> episodes = _episodes();
  final starter = Starter();
  // Full details carry the streams the badges and track choices need.
  Load<Item?>? full;

  // The still with the focus, or last had it; and the episode whose details
  // and buttons show, which follows it once focus settles.
  final _col = ValueNotifier<int>(0);
  int get col => _col.value;
  set col(int v) => _col.value = v;
  String? shownId;
  _Zone zone = _Zone.strip;
  bool moreOpen = false;
  Timer? _settleTimer;

  // The episode to land on when the season's episodes arrive: the one asked
  // for, else the season's next one. A reload of the same season keeps the
  // episode and the focus where they are.
  late String? _pending = widget.episode;
  bool _landing = true;
  List<Item>? _landed;

  final _stills = <int, FocusEntry>{};
  FocusEntry? _home;
  final _tabKeys = <String, GlobalKey>{};
  final _tabsScroll = ScrollController();
  bool _showCast = false;
  String _scope = 'main';

  @override
  void initState() {
    super.initState();
    for (final l in [show, seasons, starter, revealed, versions]) {
      l.addListener(_changed);
    }
    seasons.addListener(_showActiveTab);
    nav.current.addListener(_focusMoved);
    player.lastPlayed.addListener(_played);
    lastSeason[widget.show] = season;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = Scope.of(context);
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    _col.dispose();
    _tabsScroll.dispose();
    versions.removeListener(_changed);
    revealed.removeListener(_changed);
    nav.current.removeListener(_focusMoved);
    player.lastPlayed.removeListener(_played);
    for (final l in [show, seasons, starter, episodes, full]) {
      l?.dispose();
    }
    super.dispose();
  }

  void _changed() {
    if (!_showCast && (show.value?.item.cast?.isNotEmpty ?? false)) {
      afterFrame(() {
        if (mounted && !_showCast) setState(() => _showCast = true);
      });
    }
    if (mounted) setState(() {});
  }

  Load<({String season, List<Item> list})> _episodes() {
    final key = season;
    return Load(() async => (season: key, list: await session.provider.children(key)))..addListener(_episodesChanged);
  }

  // Null until the season's own episodes arrive; another season's, or a
  // failed load, doesn't stand in for them.
  List<Item>? get _list {
    if (episodes.error != null) return null;
    final e = episodes.value;
    return e != null && e.season == season ? e.list : null;
  }

  List<Item>? get _seasons => seasons.value;
  bool get _tabbed => (_seasons?.length ?? 0) > 1;
  Item? get _shown => _list?.where((e) => e.id == shownId).firstOrNull;

  void _episodesChanged() {
    final list = _list;
    if (list != null && !identical(list, _landed)) _land(list);
    _changed();
  }

  void _land(List<Item> list) {
    _landed = list;
    final want = _pending;
    _pending = null;
    final keep = !_landing && want == null && list.any((e) => e.id == shownId);
    _landing = false;
    if (keep) return;
    final e = (want != null ? list.where((x) => x.id == want).firstOrNull : null) ?? nextEpisode(list);
    if (e == null) return;
    final i = list.indexOf(e);
    col = i;
    _show(e.id);
    // The stills build in this frame; focusing after it keeps the buttons
    // that just appeared from taking the focus first.
    afterFrame(() {
      final still = _stills[i];
      if (still != null && still.connected) nav.focusLater(still);
    });
  }

  void _show(String? id) {
    shownId = id;
    if (id != null && full?.value?.id != id) {
      full?.dispose();
      full = Load<Item?>(() => session.provider.item(id).catchError((Object _) => null), reload: false)..addListener(_changed);
    }
  }

  // Coming back from the player, show the episode that played last.
  void _played() {
    final item = player.lastPlayed.value;
    if (item?.kind != Kind.episode || item!.show?.id != widget.show || item.season == null) return;
    _pending = item.id;
    _landing = true;
    if (item.season!.id != season) return _choose(item.season!.id, keepPending: true);
    final list = _list;
    if (list != null) _land(list);
    _changed();
  }

  void _choose(String id, {bool keepPending = false}) {
    if (id == season) return;
    if (!keepPending) _pending = null;
    _landing = true;
    _show(null);
    col = 0;
    season = id;
    lastSeason[widget.show] = id;
    _stills.clear();
    episodes.dispose();
    episodes = _episodes();
    _showActiveTab();
    _changed();
  }

  // A panel takes the focus outside the page; the page keeps its look under it.
  void _focusMoved() {
    final e = nav.current.value;
    if (e == null || e.scope != _scope) return;
    final z = _zones[e.options.group];
    if (z != null && z != zone) setState(() => zone = z);
  }

  void _focusStill(int i) {
    _col.value = i;
    final e = _list?.elementAtOrNull(i);
    if (e == null) return;
    // Show episode details lasts until focus leaves the episode.
    if (revealed.value != e.id) revealed.value = null;
    _settleTimer?.cancel();
    _settleTimer = Timer(_settle, () {
      if (mounted) setState(() => _show(e.id));
    });
  }

  // Long season names can run past the Home button; the tabs scroll so the
  // focused or active one shows in full.
  void _showTab(String id) {
    final ro = _tabKeys[id]?.currentContext?.findRenderObject();
    if (ro == null || !_tabsScroll.hasClients) return;
    final vp = RenderAbstractViewport.of(ro);
    final lead = vp.getOffsetToReveal(ro, 0.0).offset;
    final trail = vp.getOffsetToReveal(ro, 1.0).offset;
    final pos = _tabsScroll.position;
    final cur = pos.pixels;
    final double target;
    if (trail > cur) {
      target = trail;
    } else if (lead < cur) {
      target = lead;
    } else {
      return;
    }
    final clamped = target.clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if ((clamped - cur).abs() < 0.5) return;
    final move = AppTheme.of(context).move;
    if (move == Duration.zero) {
      _tabsScroll.jumpTo(clamped);
    } else {
      _tabsScroll.animateTo(clamped, duration: move, curve: ease);
    }
  }

  void _showActiveTab() => afterFrame(() {
        if (mounted) _showTab(season);
      });

  bool _stillArrow(Direction d) => d == Direction.up && _tabbed && nav.focusGroup('tabs');

  List<DetailMoreOption> _moreOptions(Item e) => [
        if (hidden(e)) DetailMoreOption(label: t('action.reveal'), icon: 'info', onSelect: () => revealed.value = shownId),
        DetailMoreOption(label: t('action.goToShow'), icon: 'show', onSelect: _goToShow),
      ];

  // The show page, returning to it when this screen was opened from it.
  void _goToShow() {
    final s = stack.value;
    final below = s.length > 1 ? s[s.length - 2].route : null;
    if (below is ShowRoute && below.id == widget.show) {
      pop();
    } else {
      push(ShowRoute(widget.show));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = show.value;
    final top = _tabbed ? 150.0 : 96.0;
    final scrolled = zone == _Zone.cast;
    final shift = scrolled ? top + _strip - _scrolledTop : 0.0;
    final episode = _shown;
    final shown = episode == null ? null : chosenProgress(episode);
    final failed = s == null && show.error != null;
    final move = AppTheme.of(context).move;
    return Stack(clipBehavior: Clip.none, children: [
      Positioned.fill(child: Backdrop(art: s?.item.art.backdrop, colors: s?.item.art.colors)),
      Positioned.fill(child: ScrollDim(on: scrolled)),
      if (failed)
        Positioned(left: D.detailX, top: 300, child: DetailFailed(retry: show.reload))
      else ...[
        if (_tabbed) _tabs(scrolled, move),
        Positioned(
          left: D.detailX,
          top: top,
          width: 1000,
          child: AnimatedOpacity(
            opacity: scrolled ? 0 : 1,
            duration: move,
            curve: ease,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _logo(s?.item, s?.logo),
              if (shown == null) ..._detailsSkeleton() else ..._details(context, shown),
            ]),
          ),
        ),
        Positioned.fill(
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: shift),
            duration: move,
            curve: ease,
            builder: (_, y, child) => Transform.translate(offset: Offset(0, -y), child: child),
            child: Stack(clipBehavior: Clip.none, children: [
              Positioned(left: D.safeX, right: 0, top: top + _strip - 24, child: _stripView(move)),
              if (shown != null) Positioned(left: D.detailX, right: D.safeX, top: top + 628, child: _actions(shown, s?.item)),
              if (_showCast && (s?.item.cast ?? const []).isNotEmpty)
                Positioned(
                  left: D.detailX,
                  right: 0,
                  top: top + 766,
                  child: People(
                    title: t('details.cast'),
                    people: s!.item.cast!.take(20).toList(),
                    group: 'cast',
                    initial: false,
                    quietTitle: !scrolled,
                    onSelect: (p) => openPerson(s.item, p),
                  ),
                ),
            ]),
          ),
        ),
        if (moreOpen && shown != null)
          DetailMore(
            title: '${episodeCode(shown)} · ${episodeHeading(shown)}',
            descriptionTitle: clean(shown.title),
            description: hidden(shown) ? null : shown.summary,
            options: _moreOptions(shown),
            onClose: () => setState(() => moreOpen = false),
          ),
      ],
      Positioned(
        right: D.safeX,
        top: 64,
        child: DetailHead(
          onHome: (e) => _home = e,
          down: () => _stills[col],
        ),
      ),
    ]);
  }

  Widget _tabs(bool scrolled, Duration move) {
    final list = _seasons!;
    return Positioned(
      top: 60,
      left: 104,
      width: 1420,
      height: 52,
      child: AnimatedOpacity(
        opacity: scrolled ? 0 : 1,
        duration: move,
        curve: ease,
        child: SingleChildScrollView(
          controller: _tabsScroll,
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final (i, se) in list.indexed)
              Padding(
                key: _tabKeys.putIfAbsent(se.id, GlobalKey.new),
                padding: EdgeInsets.only(left: i > 0 ? 8 : 0),
                child: TabButton(
                  label: seasonName(se),
                  active: se.id == season,
                  group: 'tabs',
                  initial: false,
                  entry: () => se.id == season,
                  onArrow: (d) {
                    if (d != Direction.up || _home == null) return false;
                    nav.focusOn(_home!);
                    return true;
                  },
                  onFocus: () => _showTab(se.id),
                  onSelect: () => _choose(se.id),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _logo(Item? item, ImageSource? logo) {
    final title = OrielText(clean(item?.title), maxLines: 1, overflow: TextOverflow.ellipsis, style: inter(T.heading, weight: w750));
    return SizedBox(
      height: 64,
      child: Align(
        alignment: Alignment.bottomLeft,
        child: logo == null
            ? title
            : ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320, maxHeight: 64),
                child: Image(image: imageProvider(logo), fit: BoxFit.contain, alignment: Alignment.bottomLeft, filterQuality: FilterQuality.medium, errorBuilder: (_, _, _) => title),
              ),
      ),
    );
  }

  List<Widget> _detailsSkeleton() => const [
        Block(width: 620, height: 46, top: 26),
        Block(width: 460, height: 26, top: 22),
        Block(width: 840, height: 22, top: 22),
        Block(width: 700, height: 22, top: 14),
      ];

  List<Widget> _details(BuildContext context, Item e) {
    final f = full?.value;
    final badgeList = f != null && f.id == e.id ? badges(f) : const <String>[];
    final a = AppTheme.of(context).accent;
    final seen = Row(mainAxisSize: MainAxisSize.min, children: [
      OrielIcon('check', size: 22, color: a, strokeWidth: 3),
      const SizedBox(width: 6),
      OrielText(t('episode.watched'), style: inter(T.meta, weight: FontWeight.w600, color: a)),
    ]);
    final summary = clean(episodeText(e, e.summary));
    return [
      Padding(
        padding: const EdgeInsets.only(top: 18),
        child: OrielText(episodeHeading(e), maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(T.title, weight: w720, height: 1.15, letterSpacing: -0.01 * T.title)),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 14),
        child: SizedBox(
          height: 34,
          child: Row(children: [
            Flexible(child: MetaLine(Meta([episodeCode(e), airDate(e.released), duration(e.duration)], remaining(e), isWatched(e) ? seen : null))),
            if (badgeList.isNotEmpty) Padding(padding: const EdgeInsets.only(left: 18), child: Badges(badgeList, late: true)),
          ]),
        ),
      ),
      if (summary.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: OrielText(summary, maxLines: 3, overflow: TextOverflow.ellipsis, style: inter(T.meta, height: 1.5, color: hidden(e) ? C.ink3 : C.ink2)),
          ),
        ),
    ];
  }

  // Clipped at the page's safe edge, so stills scrolled past leave the page;
  // the padding leaves room for the focus ring and zoom.
  Widget _stripView(Duration move) {
    final list = _list;
    final below = zone == _Zone.actions || zone == _Zone.cast;
    Widget body;
    if (episodes.error != null) {
      body = Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Message(icon: 'warning', showIcon: false, title: t('details.episodesFailed'), children: [
          Button(icon: 'restart', label: t('action.retry'), initial: false, onSelect: episodes.reload),
        ]),
      );
    } else if (list == null) {
      body = Row(children: [
        for (var i = 0; i < _visible; i++)
          Container(
            margin: EdgeInsets.only(left: i > 0 ? 32 : 0),
            width: 400,
            height: 225,
            decoration: BoxDecoration(color: C.surface, borderRadius: BorderRadius.circular(D.rCard)),
          ),
      ]);
    } else if (list.isEmpty) {
      final name = _seasons?.where((x) => x.id == season).firstOrNull;
      body = OrielText(t('details.noEpisodes', {'season': name == null ? '' : seasonName(name)}), style: inter(T.meta, color: C.ink2));
    } else {
      body = ValueListenableBuilder<int>(
        valueListenable: _col,
        builder: (_, col, _) {
          final first = (col - _slot).clamp(0, (list.length - _visible).clamp(0, 1 << 30));
          return SizedBox(
            height: 225,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: -first * _step),
              duration: move,
              curve: ease,
              builder: (_, x, child) => Transform.translate(offset: Offset(x, 0), child: child),
              child: Stack(clipBehavior: Clip.none, children: [
                for (var i = (first - 2).clamp(0, list.length); i < (first + _visible + 2).clamp(0, list.length); i++)
                  Positioned(
                    key: ValueKey(list[i].id),
                    left: i * _step,
                    top: 0,
                    child: RepaintBoundary(
                      child: _Still(
                        item: list[i],
                        current: i == col,
                        below: below,
                        entry: () => i == col,
                        onEntry: (e) => _stills[i] = e,
                        onFocus: () => _focusStill(i),
                        onSelect: () => starter.start(list[i]),
                        onArrow: _stillArrow,
                      ),
                    ),
                  ),
              ]),
            ),
          );
        },
      );
    }
    return ClipRect(
      child: Padding(padding: const EdgeInsets.all(24), child: SizedBox(width: double.infinity, child: body)),
    );
  }

  Widget _actions(Item e, Item? showItem) {
    final starting = starter.value;
    final hasMore = _moreOptions(e).isNotEmpty || ((e.summary ?? '').isNotEmpty && !hidden(e));
    final buttons = <Widget>[
      Button(
        quiet: true,
        labelOnFocus: true,
        icon: 'play',
        label: starting ? t('action.starting') : ((e.position ?? 0) > 0 ? t('action.resume') : t('action.play')),
        busy: starting,
        group: 'ep-actions',
        entry: () => true,
        onSelect: () => starter.start(e),
      ),
      if ((e.position ?? 0) > 0)
        Button(quiet: true, labelOnFocus: true, icon: 'restart', label: t('action.fromStart'), group: 'ep-actions', onSelect: () => starter.start(e, true)),
      if (showItem != null && canWatchlist(showItem)) WatchlistButton(item: showItem, group: 'ep-actions', quiet: true),
      WatchedButton(item: e, group: 'ep-actions', quiet: true),
      if (hasMore)
        Button(
          quiet: true,
          icon: 'more',
          group: 'ep-actions',
          onSelect: () => setState(() => moreOpen = true),
        ),
    ];
    return Row(children: [
      actionRow(buttons),
      const Spacer(),
      // Audio, subtitle and version chips at the row's right end.
      TrackChips(key: ValueKey(e.id), item: e, group: 'ep-actions'),
    ]);
  }
}

/// One episode's still: its number, watched mark and progress. With focus
/// below the strip, the shown episode keeps a white ring and the others dim.
class _Still extends StatelessWidget {
  const _Still({
    required this.item,
    required this.current,
    required this.below,
    required this.entry,
    required this.onEntry,
    required this.onFocus,
    required this.onSelect,
    required this.onArrow,
  });
  final Item item;
  final bool current, below;
  final bool Function() entry;
  final void Function(FocusEntry e) onEntry;
  final void Function() onFocus, onSelect;
  final bool Function(Direction d) onArrow;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final p = progress(item);
    final card = DecoratedBox(
      decoration: BoxDecoration(color: C.surface, borderRadius: BorderRadius.circular(D.rCard)),
      child: SizedBox(
        width: 400,
        height: 225,
        child: Stack(fit: StackFit.expand, children: [
          RoundedNetImage(tileImageUrl(item, TileShape.wide), radius: D.rCard, opacity: below && !current ? 0.4 : 1),
          if (item.number != null)
            Positioned(
              left: 0,
              top: 0,
              child: Container(
                height: 40,
                constraints: const BoxConstraints(minWidth: 52),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: const BoxDecoration(
                  color: Color(0xd10a0b10),
                  borderRadius: BorderRadius.only(topLeft: Radius.circular(D.rCard), bottomRight: Radius.circular(D.rCard)),
                ),
                alignment: Alignment.center,
                child: OrielText('${item.number}', style: inter(T.caption, weight: w750, color: C.ink)),
              ),
            ),
          if (isWatched(item))
            Positioned(
              top: 10,
              right: 10,
              child: Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(color: Color(0xb8000000), shape: BoxShape.circle),
                alignment: Alignment.center,
                child: OrielIcon('check', size: 22, color: theme.accent, strokeWidth: 3),
              ),
            ),
          if (p > 0)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: DecoratedBox(
                decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(3)),
                child: SizedBox(
                  height: 6,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: p,
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: theme.accent, borderRadius: BorderRadius.circular(3)),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
    return Focusable(
      onEntry: onEntry,
      options: FocusOptions(
        group: 'episodes',
        entry: entry,
        label: episodeHeading(item),
        onFocus: onFocus,
        onSelect: onSelect,
        onPlay: onSelect,
        onArrow: onArrow,
      ),
      builder: (context, focused) => AnimatedScale(
        scale: focused ? theme.zoom : 1,
        duration: theme.move,
        curve: ease,
        child: Ring(
          on: focused || (below && current),
          color: focused ? null : const Color(0x8cffffff),
          radius: D.rCard,
          child: card,
        ),
      ),
    );
  }
}
