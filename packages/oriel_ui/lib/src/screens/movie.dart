// Movie details, playback and watched controls, followed by cast, extras
// and recommendations.

import 'package:oriel_media/oriel_media.dart' as media show Row;

import '../ui.dart';
import 'details.dart';

class Movie extends StatefulWidget {
  const Movie({super.key, required this.id});
  final String id;

  @override
  State<Movie> createState() => _MovieState();
}

enum _Panel { more, description }

class _MovieState extends State<Movie> {
  late final meta = loadItem(widget.id, logo: true);
  late final more = Load<List<media.Row>>(() => session.provider.related(widget.id).catchError((Object _) => <media.Row>[]), reload: false);
  final starter = Starter();
  _Panel? panel;
  final _scroll = ValueNotifier<double>(0);
  FocusEntry? _play;

  @override
  void initState() {
    super.initState();
    for (final l in [meta, more, starter]) {
      l.addListener(_changed);
    }
  }

  @override
  void dispose() {
    meta.dispose();
    more.dispose();
    starter.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  List<PanelOption<VoidCallback>> _moreOptions(Item m) => [
        if ((m.summary ?? '').isNotEmpty)
          PanelOption(label: t('action.description'), value: () => setState(() => panel = _Panel.description), icon: 'info'),
        for (final c in m.collections ?? const <Tag>[])
          PanelOption(
            label: t('details.inCollection', {'collection': c.title}),
            value: () {
              setState(() => panel = null);
              if (c.id != null && m.library != null) push(TitlesRoute(m.library!, c.title, collection: c.id));
            },
            icon: 'movie',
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
        Positioned(left: D.detailX, top: 104, width: 1400, child: DetailInfo(scroll: _scroll, lead: detailLead, child: _info(m.item, m.logo))),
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
              for (final hub in (more.value ?? const <media.Row>[]).take(3))
                TileRow(key: ValueKey(hub.id), title: hubTitle(hub), items: hub.items, group: 'related-${hub.id}', onSelect: open),
            ],
          ),
        ),
        if (panel == _Panel.more)
          Panel<VoidCallback>(title: clean(m.item.title), options: _moreOptions(m.item), onChoose: (run) => run(), onClose: () => setState(() => panel = null)),
        if (panel == _Panel.description) Reader(title: clean(m.item.title), text: m.item.summary ?? '', onClose: () => setState(() => panel = null)),
      ],
      Positioned(right: D.safeX, top: 64, child: DetailHead(down: () => _play)),
    ]);
  }

  Widget _info(Item item, ImageSource? logo) {
    final starting = starter.value;
    final position = (item.position ?? 0) > 0;
    final tagline = item.tagline;
    final credits = [...?item.genres?.take(3), ...?item.directors?.take(1).map((d) => t('directedBy', {'name': d}))];
    return Info(
      item: item,
      logo: logo,
      meta: metaFor(item, false),
      badges: badges(item),
      summary: (tagline?.isNotEmpty ?? false) ? '$tagline  ${item.summary ?? ''}' : item.summary,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Text(credits.join(' · '), maxLines: 1, softWrap: false, overflow: TextOverflow.clip, style: inter(T.caption, color: C.ink3, height: 1.35)),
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
            WatchlistButton(item: item),
            WatchedButton(item: item),
            if (_moreOptions(item).isNotEmpty) Button(icon: 'more', group: 'actions', onSelect: () => setState(() => panel = _Panel.more)),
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
