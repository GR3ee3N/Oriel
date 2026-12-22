// Grids of titles outside a library's own page: a collection, a playlist or
// a person's titles; the profile's playlists; its Watchlist; and a
// Watchlist title the server doesn't have.

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../actions.dart';
import '../data.dart';
import '../format.dart';
import '../i18n.dart';
import '../router.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/backdrop.dart';
import '../widgets/controls.dart';
import '../widgets/grid.dart';
import '../widgets/info.dart';
import '../widgets/page_head.dart';
import '../widgets/panel.dart';
import '../widgets/rail.dart';
import '../widgets/status.dart';
import '../widgets/text.dart';
import 'details.dart';

/// Full-width grid of a collection's members, a playlist or a person's
/// titles in one library, with Home at the top right. With [queue], Play all
/// and Shuffle play all of it through a play queue.
class Titles extends StatefulWidget {
  const Titles({super.key, required this.title, required this.listKey, required this.load, this.queue});
  final String title, listKey;
  final Future<Paged<Item>> Function(int start, int size) load;
  final QueueSource Function(bool shuffle)? queue;

  @override
  State<Titles> createState() => _TitlesState();
}

class _TitlesState extends State<Titles> {
  int? total;

  @override
  Widget build(BuildContext context) {
    final actions = widget.queue != null && (total ?? 0) > 0;
    return Stack(children: [
      const Positioned.fill(child: ScreenBg()),
      Positioned(left: D.detailX, top: 72, child: PageHead(title: widget.title, note: total != null ? t('count.titles', {'n': total!}) : null)),
      if (actions)
        Positioned(
          left: D.detailX,
          top: 168,
          child: actionRow([
            Button(icon: 'play', label: t('action.playAll'), group: 'actions', onSelect: () => playAll(widget.queue!(false))),
            Button(icon: 'shuffle', label: t('action.shuffle'), group: 'actions', onSelect: () => playAll(widget.queue!(true))),
          ]),
        ),
      Positioned(
        left: D.detailX - 24,
        top: actions ? 252 : 160,
        width: 1488,
        bottom: 0,
        child: Grid(
          listKey: widget.listKey,
          load: widget.load,
          onSelect: open,
          onTotal: (n) => setState(() => total = n),
          empty: Message(icon: 'movie', title: t('library.empty', {'library': widget.title})),
        ),
      ),
      const Positioned(right: D.safeX, top: 64, child: DetailHead()),
    ]);
  }
}

/// The profile's video playlists. The rail lists this page only when there are some.
class Playlists extends StatelessWidget {
  const Playlists({super.key});

  @override
  Widget build(BuildContext context) => Stack(children: [
        const Positioned.fill(child: ScreenBg()),
        Positioned(left: D.rootX, top: 72, child: PageHead(title: t('nav.playlists'))),
        Positioned(
          left: D.rootX - 24,
          top: 160,
          width: 1488,
          bottom: 0,
          child: Grid(
            listKey: 'playlists',
            load: (start, size) => session.provider.playlists(PageRange(start, size)),
            onSelect: open,
            empty: Message(icon: 'playlist', title: t('playlists.empty'), body: t('playlists.emptyHint')),
          ),
        ),
        const Positioned(right: D.safeX, top: 64, child: Clock()),
        const Positioned.fill(child: Rail()),
      ]);
}

/// The profile's Watchlist. Titles the server has open their page; the
/// others are dimmed and open an information page.
class WatchlistPage extends StatefulWidget {
  const WatchlistPage({super.key});

  @override
  State<WatchlistPage> createState() => _WatchlistState();
}

enum _WatchlistSort { added, title }

class _WatchlistState extends State<WatchlistPage> {
  final list = session.provider.watchlist!;
  List<Item>? items;
  bool failed = false, loaded = false, matching = false;
  // guid → the server's copy, or null when no library has the title.
  final copies = <String, Item?>{};
  _WatchlistSort sort = _WatchlistSort.added;
  bool localOnly = false, panel = false;
  int _request = 0;
  int _generation = 0;

  static final _sorts = [
    PanelOption(label: t('sort.watchlistAdded'), value: _WatchlistSort.added),
    PanelOption(label: t('sort.title'), value: _WatchlistSort.title),
  ];

  @override
  void initState() {
    super.initState();
    list.version.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    list.version.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final n = ++_request;
    try {
      final got = await list.items();
      if (n != _request || !mounted) return;
      final guids = [for (final item in got) ?item.guid];
      setState(() {
        items = got;
        copies.clear();
        matching = guids.isNotEmpty;
        loaded = true;
        failed = false;
        _generation++;
      });
      if (matching) _match(guids, n);
    } catch (e) {
      log('watchlist: $e');
      if (n != _request || !mounted) return;
      setState(() {
        loaded = true;
        failed = items == null;
        matching = false;
      });
    }
  }

  Future<void> _match(List<String> guids, int request) async {
    final found = await list.copies(guids).then<Map<String, Item>?>((v) => v).catchError((Object _) => null);
    if (request != _request || !mounted) return;
    setState(() {
      matching = false;
      if (found == null) return;
      for (final g in guids) {
        copies[g] = found[g];
      }
      _generation++;
    });
  }

  List<Item> get shown {
    var l = items ?? const <Item>[];
    if (localOnly) l = l.where((m) => copies[m.guid] != null).toList();
    if (sort == _WatchlistSort.title) l = [...l]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return l;
  }

  void _select(Item item) {
    final guid = item.guid;
    if (guid == null) return;
    final copy = copies[guid];
    if (copy != null) return open(copy);
    push(RemoteRoute(guid, item.title));
  }

  bool _missing(Item m) => copies.containsKey(m.guid) && copies[m.guid] == null;

  (String, String)? _lines(Item m) => _missing(m) ? (m.title, t('details.notOnServer', {'server': session.serverName ?? ''})) : null;

  @override
  Widget build(BuildContext context) {
    final all = items ?? const <Item>[];
    final known = all.every((m) => m.guid == null || copies.containsKey(m.guid));
    final local = all.where((m) => copies[m.guid] != null).length;
    final server = session.serverName ?? '';
    final library = session.libraries.firstOrNull;
    final total = t('count.titles', {'n': all.length});
    final availability = matching ? 'watchlist.checking' : (known ? 'watchlist.emptyLocal' : 'watchlist.checkFailed');
    final summary = switch (all.length) {
      0 => null,
      _ when !known || (localOnly && local == 0) => total,
      _ when localOnly => t('count.of', {'shown': local, 'total': total}),
      _ => t('watchlist.summary', {'local': local, 'total': all.length, 'server': server}),
    };
    return Stack(children: [
      const Positioned.fill(child: ScreenBg()),
      Positioned(
        left: D.rootX,
        top: 72,
        child: PageHead(title: t('nav.watchlist'), note: summary),
      ),
      if (all.isEmpty && (loaded || failed))
        Positioned(
          left: D.rootX,
          top: 330,
          child: Message(
            icon: failed ? 'warning' : 'watchlist',
            title: failed ? t('watchlist.loadFailed', {'service': list.service}) : t('watchlist.empty'),
            children: [
              if (failed) Button(icon: 'restart', label: t('action.retry'), autofocus: true, onSelect: _load),
              if (!failed && library != null)
                Button(
                  icon: 'movie',
                  label: t('action.browse', {'library': library.title}),
                  autofocus: true,
                  onSelect: () => tab(LibraryRoute(library.id, library.title, library.kind)),
                ),
            ],
          ),
        ),
      if (all.isNotEmpty) ...[
        Positioned(
          left: D.rootX,
          right: D.safeX,
          top: 160,
          child: Row(children: [
            Chip(icon: 'sort', label: t('library.sort'), value: _sorts.firstWhere((s) => s.value == sort).label, group: 'tools', onSelect: () => setState(() => panel = true)),
            const SizedBox(width: 14),
            Chip(label: t('library.show'), value: localOnly ? server : t('library.all'), on: localOnly, group: 'tools', onSelect: () => setState(() => localOnly = !localOnly)),
          ]),
        ),
        Positioned(
          left: D.rootX - 24,
          top: 228,
          width: 1488,
          bottom: 0,
          child: Grid(
            listKey: '${sort.name}/$localOnly/$_generation',
            load: (start, size) {
              final l = shown;
              return Future.value(Paged(l.length, l.skip(start).take(size).toList()));
            },
            onSelect: _select,
            dim: _missing,
            lines: _lines,
            empty: localOnly
                ? Message(
                    icon: 'watchlist',
                    showIcon: false,
                    title: t(availability),
                    children: [Button(label: t('watchlist.showAll'), autofocus: true, onSelect: () => setState(() => localOnly = false))],
                  )
                : null,
          ),
        ),
      ],
      const Positioned(right: D.safeX, top: 64, child: Clock()),
      const Positioned.fill(child: Rail()),
      if (panel)
        Panel<_WatchlistSort>(
          title: t('library.sort'),
          options: _sorts,
          selected: sort,
          onChoose: (v) => setState(() {
            panel = false;
            sort = v;
          }),
          onClose: () => setState(() => panel = false),
        ),
    ]);
  }
}

/// A Watchlist title that no library on the current server has.
class Remote extends StatefulWidget {
  const Remote({super.key, required this.guid, required this.title});
  final String guid, title;

  @override
  State<Remote> createState() => _RemoteState();
}

class _RemoteState extends State<Remote> {
  final list = session.provider.watchlist!;
  Item? view;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    list.details(widget.guid).then<Item?>((v) => v).catchError((Object _) => null).then((v) {
      if (mounted) setState(() => view = v);
    });
  }

  void _remove() {
    if (busy) return;
    setState(() => busy = true);
    list.set(widget.guid, false).then((_) {
      notice(t('watchlist.removed'));
      if (mounted) pop();
    }).catchError((Object _) {
      notice(t('watchlist.failed', {'service': list.service}));
      if (mounted) setState(() => busy = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final v = view;
    final item = v ?? Item(id: widget.guid, kind: Kind.movie, title: widget.title);
    return Stack(children: [
      Positioned.fill(child: Backdrop(art: v?.art.backdrop)),
      Positioned(
        left: D.detailX,
        top: 104,
        width: 1400,
        child: DetailInfo(
          child: Info(
            item: item,
            meta: v != null ? metaFor(v) : null,
            badges: v != null ? badges(v) : const [],
            summary: v?.summary,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: OrielText((v?.genres ?? const []).take(3).join(' · '), maxLines: 1, softWrap: false, style: inter(T.caption, color: C.ink3, height: 1.35)),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 18),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 840),
                  child: OrielText(t('details.notOnServer', {'server': session.serverName ?? ''}), style: inter(T.meta, color: C.ink2, height: 1.5)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 34),
                child: Button(icon: 'close', label: t('action.removeWatchlist'), busy: busy, autofocus: true, group: 'actions', onSelect: _remove),
              ),
            ],
          ),
        ),
      ),
      const Positioned(right: D.safeX, top: 64, child: DetailHead()),
    ]);
  }
}
