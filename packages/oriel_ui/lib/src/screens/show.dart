// Show details with a row of seasons, cast and related shows. The main button names the episode it starts: the server's next
// episode, else the first season's part-watched or first unwatched one,
// else its first. A show with one season lists its episodes in place of a
// single poster.

import 'package:flutter/widgets.dart';
import 'package:oriel_media/oriel_media.dart';

import '../actions.dart';
import '../data.dart';
import '../format.dart';
import '../frame.dart';
import '../i18n.dart';
import '../nav.dart';
import '../router.dart';
import '../session.dart';
import '../spoilers.dart';
import '../theme.dart';
import '../widgets/backdrop.dart';
import '../widgets/controls.dart';
import '../widgets/info.dart';
import '../widgets/item_actions.dart';
import '../widgets/load.dart';
import '../widgets/people.dart';
import '../widgets/row.dart';
import '../widgets/shelf.dart';
import '../widgets/status.dart';
import '../widgets/text.dart';
import '../widgets/tile.dart';
import 'details.dart';

// The first row's heading sits at y=566 under the info and stays there while
// the row has the focus; rows below scroll up to y=182.
const _showLead = 384.0;

/// "2 of 9 watched", or "9 episodes" before any is watched.
String seasonCaption(Item season) {
  final e = season.episodes;
  if (e == null || e.total == 0) return '';
  return e.watched > 0 ? t('count.watchedOf', {'watched': e.watched, 'total': e.total}) : t('count.episodes', {'n': e.total});
}

class ShowPage extends StatefulWidget {
  const ShowPage({super.key, required this.id});
  final String id;

  @override
  State<ShowPage> createState() => _ShowPageState();
}

class _ShowPageState extends State<ShowPage> {
  late final show = loadItem(widget.id, logo: true);
  late final seasons = Load<List<Item>>(() => session.provider.children(widget.id));
  late final more = Load<List<MediaRow>>(() => session.provider.related(widget.id).catchError((Object _) => <MediaRow>[]), reload: false);
  final starter = Starter();
  // Episodes of the only season, for its row, or of the first season when
  // the server names no next episode, for the main button.
  Load<({String season, List<Item> list})>? episodes;
  String? _episodesFor;
  // The main button's episode with its streams, for the badges.
  Load<Item?>? targetFull;
  String? _targetFullId;
  bool moreOpen = false;
  final _scroll = ValueNotifier<double>(0);
  FocusEntry? _play;
  final _seasonTiles = <String, FocusEntry>{};
  String _scope = 'main';

  @override
  void initState() {
    super.initState();
    for (final l in [show, seasons, more, starter]) {
      l.addListener(_changed);
    }
    stack.addListener(_shown);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = Scope.of(context);
  }

  @override
  void dispose() {
    stack.removeListener(_shown);
    for (final l in [show, seasons, more, starter, episodes, targetFull]) {
      l?.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    final want = _episodeSeason();
    if (want != _episodesFor) {
      episodes?.removeListener(_changed);
      episodes?.dispose();
      episodes = want == null ? null : (Load(() async => (season: want, list: await session.provider.children(want)))..addListener(_changed));
      _episodesFor = want;
    }
    final target = _target();
    if (target?.id != _targetFullId) {
      targetFull?.removeListener(_changed);
      targetFull?.dispose();
      _targetFullId = target?.id;
      targetFull = target == null
          ? null
          : (Load<Item?>(() => session.provider.item(target.id).catchError((Object _) => null), reload: false)..addListener(_changed));
    }
    if (mounted) setState(() {});
  }

  // Back from a season screen focuses the poster of the season it showed last.
  void _shown() {
    if (top().scope != _scope || _single) return;
    final id = lastSeason[widget.id];
    final tile = id == null ? null : _seasonTiles[id];
    final now = nav.current.value;
    if (tile == null || now == null || now == tile || !_seasonTiles.containsValue(now)) return;
    afterFrame(() {
      if (mounted && tile.connected) nav.focusOn(tile);
    });
  }

  Item? get _next => show.value?.item.next;
  List<Item>? get _seasons => seasons.value;
  bool get _single => _seasons?.length == 1;

  String? _episodeSeason() {
    final list = _seasons;
    if (list == null || list.isEmpty || show.value == null) return null;
    if (list.length == 1) return list.first.id;
    return _next != null ? null : firstSeason(list);
  }

  // Null until that season's own episodes arrive.
  List<Item>? get _episodeList {
    final e = episodes;
    if (e == null || e.error != null) return null;
    final v = e.value;
    return v != null && v.season == _episodeSeason() ? v.list : null;
  }

  Item? _target() => _next ?? nextEpisode(_episodeList);

  void _openSeason(Item season, [Item? episode]) => push(SeasonRoute(widget.id, season.id, episode?.id));

  void _retry() {
    if (show.error != null) show.reload();
    if (seasons.error != null) seasons.reload();
  }

  @override
  Widget build(BuildContext context) {
    final s = show.value;
    // Without its seasons the page has nothing to play, so either failure offers Try again.
    final failed = (s == null && show.error != null) || (_seasons == null && seasons.error != null);
    return Stack(children: [
      Positioned.fill(child: Backdrop(art: s?.item.art.backdrop, colors: s?.item.art.colors)),
      Positioned.fill(child: ScrollDim(scroll: _scroll, lead: _showLead)),
      if (failed)
        Positioned(left: D.detailX, top: 300, child: DetailFailed(retry: _retry))
      else if (s == null)
        const DetailSkeleton(show: true)
      else ...[
        Positioned(left: D.detailX, top: 104, width: 1400, child: DetailInfo(scroll: _scroll, lead: _showLead, child: _info(s.item, s.logo))),
        Positioned(
          top: 160,
          left: 96,
          right: 0,
          bottom: 0,
          child: Shelf(
            inset: 24,
            lead: _showLead,
            scroll: _scroll,
            children: [
              // The next row starts below the screen while the first row has the focus.
              ConstrainedBox(constraints: const BoxConstraints(minHeight: 520 - 44), child: _firstRow()),
              if ((s.item.cast ?? const []).isNotEmpty)
                People(title: t('details.cast'), people: s.item.cast!.take(20).toList(), group: 'cast', onSelect: (p) => openPerson(s.item, p)),
              for (final hub in (more.value ?? const <MediaRow>[]).take(2))
                TileRow(key: ValueKey(hub.id), title: hubTitle(hub), items: hub.items, group: 'related-${hub.id}', onSelect: open),
            ],
          ),
        ),
        if (moreOpen)
          DetailMore(
            title: clean(s.item.title),
            description: s.item.summary,
            onClose: () => setState(() => moreOpen = false),
          ),
      ],
      Positioned(right: D.safeX, top: 64, child: DetailHead(down: () => _play?.connected == true ? _play : null)),
    ]);
  }

  Widget _firstRow() {
    final list = _seasons;
    Widget note(String text) => SizedBox(height: 300, child: Padding(padding: const EdgeInsets.only(top: 20), child: OrielText(text, style: inter(T.meta, color: C.ink2))));
    if (list != null && list.isEmpty) return const SizedBox.shrink();
    if (_single && episodes?.error != null) return note(t('details.episodesFailed'));
    if (_single && _episodeList?.isEmpty == true) return note(t('details.noEpisodes', {'season': seasonName(list!.first)}));
    if (_single) {
      return TileRow(
        title: t('details.episodes'),
        items: _episodeList,
        shape: TileShape.wide,
        group: 'episodes',
        enterKey: _target()?.id,
        lines: (e) => (
          [e.number != null ? '${e.number}.' : '', clean(episodeTitle(e))].where((x) => x.isNotEmpty).join(' '),
          remaining(e).isNotEmpty ? remaining(e) : duration(e.duration),
        ),
        onSelect: (e) => _openSeason(list!.first, e),
      );
    }
    return _SeasonRow(
      seasons: list,
      enterKey: firstSeason(list, _next),
      onTile: (id, e) => _seasonTiles[id] = e,
      onSelect: _openSeason,
    );
  }

  Widget _info(Item item, ImageSource? logo) {
    final starting = starter.value;
    final target = _target();
    final full = targetFull?.value;
    final waiting = target == null && episodes?.error == null && _seasons?.isNotEmpty != false;
    final length = target == null ? null : (remaining(target).isNotEmpty ? remaining(target) : duration(target.duration));
    final label = target == null ? t('action.play') : t((target.position ?? 0) > 0 ? 'action.resumeEpisode' : 'action.playEpisode', {'code': shortCode(target)});
    return Info(
      item: item,
      logo: logo,
      meta: metaFor(item),
      badges: full != null && full.id == target?.id ? badges(full) : const [],
      badgesLate: true,
      summary: item.summary,
      summaryLines: 2,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 34),
          child: actionRow([
            if (target != null || waiting)
              Button(
                icon: 'play',
                label: starting ? t('action.starting') : label,
                sub: starting ? null : length,
                busy: starting,
                group: 'actions',
                autofocus: true,
                onEntry: (e) => _play = e,
                onSelect: () {
                  final n = _target();
                  if (n != null) starter.start(n);
                },
              ),
            if (canWatchlist(item)) WatchlistButton(item: item),
            WatchedButton(item: item),
            if ((item.summary ?? '').isNotEmpty) Button(icon: 'more', group: 'actions', onSelect: () => setState(() => moreOpen = true)),
          ]),
        ),
      ],
    );
  }
}

/// The seasons row; it hands each poster's focus entry to the page.
class _SeasonRow extends StatelessWidget {
  const _SeasonRow({required this.seasons, required this.enterKey, required this.onTile, required this.onSelect});
  final List<Item>? seasons;
  final String? enterKey;
  final void Function(String id, FocusEntry e) onTile;
  final void Function(Item season) onSelect;

  @override
  Widget build(BuildContext context) => TileRow(
        title: t('details.seasons'),
        items: seasons,
        group: 'seasons',
        enterKey: enterKey,
        lines: (se) => (seasonName(se), seasonCaption(se)),
        onTileEntry: onTile,
        onSelect: onSelect,
      );
}
