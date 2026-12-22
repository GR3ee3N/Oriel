// Movie details, playback and watched controls, followed by cast, extras
// and recommendations.

import 'package:flutter/widgets.dart';
import 'package:oriel_media/oriel_media.dart';

import '../actions.dart';
import '../format.dart';
import '../i18n.dart';
import '../nav.dart';
import '../router.dart';
import '../session.dart';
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

class Movie extends StatefulWidget {
  const Movie({super.key, required this.id});
  final String id;

  @override
  State<Movie> createState() => _MovieState();
}

class _MovieState extends State<Movie> {
  late final meta = loadItem(widget.id, logo: true);
  late final more = Load<List<MediaRow>>(() => session.provider.related(widget.id).catchError((Object _) => <MediaRow>[]), reload: false);
  final starter = Starter();
  bool moreOpen = false;
  final _scroll = ValueNotifier<double>(0);
  FocusEntry? _play;

  @override
  void initState() {
    super.initState();
    for (final l in [meta, more, starter, versions]) {
      l.addListener(_changed);
    }
  }

  @override
  void dispose() {
    versions.removeListener(_changed);
    meta.dispose();
    more.dispose();
    starter.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  List<DetailMoreOption> _collectionOptions(Item m) => [
        for (final c in m.collections ?? const <Tag>[])
          DetailMoreOption(
            label: t('details.inCollection', {'collection': c.title}),
            icon: 'movie',
            onSelect: () {
              if (c.id != null && m.library != null) push(TitlesRoute(m.library!, c.title, collection: c.id));
            },
          ),
      ];

  @override
  Widget build(BuildContext context) {
    final m = meta.value;
    final item = m?.item;
    return Stack(children: [
      Positioned.fill(child: Backdrop(art: item?.art.backdrop, colors: item?.art.colors)),
      Positioned.fill(child: ScrollDim(scroll: _scroll, lead: detailLead)),
      if (meta.error != null && m == null)
        Positioned(left: D.detailX, top: 300, child: DetailFailed(retry: meta.reload))
      else if (m == null)
        const DetailSkeleton()
      else ...[
        Positioned(left: D.detailX, top: 104, width: 1400, child: DetailInfo(scroll: _scroll, lead: detailLead, child: _info(chosenProgress(m.item), m.logo))),
        Positioned(
          top: 160,
          left: 96,
          right: 0,
          bottom: 0,
          child: Shelf(
            inset: 24,
            lead: detailLead,
            scroll: _scroll,
            children: [
              if ((m.item.cast ?? const []).isNotEmpty)
                People(title: t('details.cast'), people: m.item.cast!.take(20).toList(), group: 'cast', onSelect: (p) => openPerson(m.item, p)),
              if ((m.item.extras ?? const []).isNotEmpty)
                TileRow(
                  title: t('details.extras'),
                  items: m.item.extras,
                  shape: TileShape.wide,
                  group: 'extras',
                  lines: (x) => (clean(x.title), duration(x.duration)),
                  onSelect: (x) => starter.start(x),
                ),
              for (final hub in (more.value ?? const <MediaRow>[]).take(3))
                TileRow(key: ValueKey(hub.id), title: hubTitle(hub), items: hub.items, group: 'related-${hub.id}', onSelect: open),
            ],
          ),
        ),
        if (moreOpen)
          DetailMore(
            title: clean(m.item.title),
            description: m.item.summary,
            options: _collectionOptions(m.item),
            onClose: () => setState(() => moreOpen = false),
          ),
      ],
      Positioned(right: D.safeX, top: 64, child: DetailHead(down: () => _play)),
    ]);
  }

  Widget _info(Item item, ImageSource? logo) {
    final starting = starter.value;
    final position = (item.position ?? 0) > 0;
    final tagline = item.tagline;
    final credits = [...?item.genres?.take(3), ...?item.directors?.take(1).map((d) => t('directedBy', {'name': d}))];
    final hasMore = (item.summary ?? '').isNotEmpty || _collectionOptions(item).isNotEmpty;
    return Info(
      item: item,
      logo: logo,
      meta: metaFor(item, false),
      badges: badges(item),
      summary: (tagline?.isNotEmpty ?? false) ? '$tagline  ${item.summary ?? ''}' : item.summary,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: OrielText(credits.join(' · '), maxLines: 1, softWrap: false, overflow: TextOverflow.clip, style: inter(T.caption, color: C.ink3, height: 1.35)),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 34),
          child: actionRow([
            Button(
              icon: 'play',
              label: starting ? t('action.starting') : (position ? t('action.resume') : t('action.play')),
              sub: starting ? null : (remaining(item).isNotEmpty ? remaining(item) : duration(item.duration)),
              busy: starting,
              group: 'actions',
              autofocus: true,
              onEntry: (e) => _play = e,
              onSelect: () => starter.start(item),
            ),
            if (position) Button(icon: 'restart', label: t('action.fromStart'), group: 'actions', onSelect: () => starter.start(item, true)),
            if (canWatchlist(item)) WatchlistButton(item: item),
            WatchedButton(item: item),
            if (hasMore) Button(icon: 'more', group: 'actions', onSelect: () => setState(() => moreOpen = true)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 22),
          child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 52), child: TrackChips(item: item)),
        ),
      ],
    );
  }
}
