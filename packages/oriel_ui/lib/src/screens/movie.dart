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
  late final more = Load<List<media.Row>>(() => provider().related(widget.id).catchError((Object _) => <media.Row>[]), reload: false);
  final starter = Starter();
  _Panel? panel;
  double scroll = 0;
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
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  List<PanelOption<String>> _moreOptions(Item m) => [
        if ((m.summary ?? '').isNotEmpty) PanelOption(label: t('action.description'), value: 'description', icon: 'info'),
        for (final c in m.collections ?? const <Tag>[]) PanelOption(label: t('details.inCollection', {'collection': c.title}), value: 'collection:${c.title}', icon: 'movie'),
      ];

  void _onMore(Item m, String value) {
    if (value == 'description') return setState(() => panel = _Panel.description);
    setState(() => panel = null);
    final tag = (m.collections ?? const <Tag>[]).where((c) => 'collection:${c.title}' == value).firstOrNull;
    if (tag?.id != null && m.library != null) push(TitlesRoute(m.library!, tag!.title, collection: tag.id));
  }

  @override
  Widget build(BuildContext context) {
    final m = meta.value;
    final item = m?.item;
    return Stack(children: [
      Positioned.fill(child: Backdrop(art: item?.art.backdrop, colors: item?.art.colors)),
      ScrollDim(on: scroll > 0),
      if (meta.error != null && m == null)
        DetailFailed(retry: meta.reload)
      else if (m == null)
        const DetailSkeleton()
      else ...[
        DetailInfo(scroll: scroll, child: _info(m.item, m.logo)),
        Shelf(
          top: 160,
          left: 96,
          inset: 24,
          lead: detailLead,
          onScroll: (px) => setState(() => scroll = px),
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
        if (panel == _Panel.more)
          Panel<String>(title: clean(m.item.title), options: _moreOptions(m.item), onChoose: (v) => _onMore(m.item, v), onClose: () => setState(() => panel = null)),
        if (panel == _Panel.description) Reader(title: clean(m.item.title), text: m.item.summary ?? '', onClose: () => setState(() => panel = null)),
      ],
      DetailHead(down: () => _play),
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
