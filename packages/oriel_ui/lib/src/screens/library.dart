// A library: Recommended (the
// server's rows for it), Library (every title, with sort, filters and A–Z)
// and Collections. View, sort and filters are saved per profile, server and
// library.

import 'package:flutter/widgets.dart';
import 'package:oriel_media/oriel_media.dart';

import '../actions.dart';
import '../format.dart';
import '../i18n.dart';
import '../nav.dart';
import '../prefs.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/backdrop.dart';
import '../widgets/controls.dart';
import '../widgets/grid.dart';
import '../widgets/hero.dart';
import '../widgets/load.dart';
import '../widgets/page_head.dart';
import '../widgets/panel.dart';
import '../widgets/rail.dart';
import '../widgets/row.dart';
import '../widgets/shelf.dart';
import '../widgets/status.dart';
import '../widgets/text.dart';
import '../widgets/tile.dart';

final _sorts = [
  (label: t('sort.title'), value: Sort.title),
  (label: t('sort.added'), value: Sort.added),
  (label: t('sort.released'), value: Sort.released),
  (label: t('sort.rating'), value: Sort.rating),
  (label: t('sort.watched'), value: Sort.watched),
  (label: t('sort.duration'), value: Sort.duration),
];

class _Field {
  const _Field(this.id, this.label, {this.values, this.movieOnly = false, this.hdr = false, this.contentRating = false});
  final FilterField id;
  final String label;

  /// Fixed values; otherwise loaded from the server.
  final List<Choice>? values;
  final bool movieOnly;

  /// Shown only on servers that filter by HDR.
  final bool hdr;

  /// Shown only on servers that filter by content rating.
  final bool contentRating;
}

final _fields = [
  _Field(FilterField.genre, t('filter.genre')),
  _Field(FilterField.year, t('filter.year')),
  _Field(FilterField.resolution, t('filter.resolution'), movieOnly: true),
  _Field(FilterField.hdr, t('filter.hdr'), values: [Choice('on', t('filter.hdrOnly'))], movieOnly: true, hdr: true),
  _Field(FilterField.contentRating, t('filter.contentRating'), contentRating: true),
];

String _queryKey(TitleQuery q) {
  final filters = q.filters.entries.map((e) => '${e.key.name}=${e.value}').toList()..sort();
  return '${q.sort.name}/${q.unwatched}/${filters.join('&')}';
}

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, required this.section, required this.title, this.type});
  final String section, title;
  final LibraryKind? type;

  @override
  State<LibraryPage> createState() => _LibraryState();
}

class _LibraryState extends State<LibraryPage> {
  late final String stateKey = '${session.user?.id}/${session.serverId}/${widget.section}';
  late LibraryState state = prefs.libraryState(stateKey);
  late final bool hasCollections = session.provider.features.collections;
  late final Load<int?> collectionCount = Load(
    () => hasCollections ? session.provider.collections(widget.section, const PageRange(0, 0)).then((p) => p.total) : Future.value(null),
    reload: false,
  )..addListener(_changed);
  final hero = HeroModel();

  LibraryKind get type => widget.type ?? session.libraries.where((s) => s.id == widget.section).firstOrNull?.kind ?? LibraryKind.movie;

  // A saved Collections view means nothing on a server that has none.
  LibraryView get view => state.view == LibraryView.collections && !hasCollections ? LibraryView.library : state.view;

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    collectionCount.dispose();
    hero.dispose();
    super.dispose();
  }

  void update({LibraryView? view, TitleQuery? query}) {
    setState(() => state = LibraryState(view: view ?? state.view, query: query ?? state.query));
    prefs.saveLibraryState(stateKey, state);
  }

  @override
  Widget build(BuildContext context) {
    final v = view;
    final count = collectionCount.value ?? 0;
    return Stack(children: [
      Positioned.fill(
        child: v == LibraryView.recommended ? ListenableBuilder(listenable: hero, builder: (_, _) => Backdrop(art: hero.art, colors: hero.colors)) : const ScreenBg(),
      ),
      Positioned(left: D.rootX, top: 72, child: PageHead(title: widget.title)),
      Positioned(
        left: D.rootX - 22,
        top: 160,
        child: Row(children: [
          TabButton(label: t('library.recommended'), active: v == LibraryView.recommended, group: 'tabs', entry: () => view == LibraryView.recommended, onSelect: () => update(view: LibraryView.recommended)),
          const SizedBox(width: 8),
          TabButton(label: t('library.library'), active: v == LibraryView.library, group: 'tabs', entry: () => view == LibraryView.library, onSelect: () => update(view: LibraryView.library)),
          if (count > 0) ...[
            const SizedBox(width: 8),
            TabButton(
              label: t('library.collections'),
              count: '$count',
              active: v == LibraryView.collections,
              group: 'tabs',
              entry: () => view == LibraryView.collections,
              onSelect: () => update(view: LibraryView.collections),
            ),
          ],
        ]),
      ),
      switch (v) {
        LibraryView.recommended => Positioned.fill(child: _Recommended(key: const ValueKey('recommended'), section: widget.section, hero: hero)),
        LibraryView.library => Positioned.fill(child: _Titles(key: const ValueKey('library'), section: widget.section, title: widget.title, type: type, state: state, update: update)),
        LibraryView.collections => Positioned(
            key: const ValueKey('collections'),
            left: D.rootX - 24,
            top: 308,
            width: 1488,
            bottom: 0,
            child: Grid(
              listKey: 'collections/${widget.section}',
              load: (start, size) => session.provider.collections(widget.section, PageRange(start, size)),
              onSelect: open,
              empty: Message(icon: 'movie', title: t('library.noCollections', {'library': widget.title}), body: t('library.noCollectionsHint')),
            ),
          ),
      },
      const Positioned(right: D.safeX, top: 64, child: Clock()),
      const Positioned.fill(child: Rail()),
    ]);
  }
}

class _Recommended extends StatefulWidget {
  const _Recommended({super.key, required this.section, required this.hero});
  final String section;
  final HeroModel hero;

  @override
  State<_Recommended> createState() => _RecommendedState();
}

class _RecommendedState extends State<_Recommended> {
  late final hubs = Load<List<MediaRow>>(() => session.provider.libraryRows(widget.section))..addListener(_changed);
  List<Item>? _shownFirst;

  @override
  void dispose() {
    hubs.dispose();
    super.dispose();
  }

  // Focus stays on the tabs when this view is chosen there, so the hero
  // starts at the first row's first title.
  void _changed() {
    final items = hubs.value?.firstOrNull?.items;
    if (items != null && items.isNotEmpty && !identical(items, _shownFirst)) {
      _shownFirst = items;
      widget.hero.show(items.first, neighbours(items, items.first));
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final rows = hubs.value ?? const <MediaRow>[];
    return Stack(children: [
      Positioned(left: D.rootX, top: 232, width: 1300, height: 260, child: RepaintBoundary(child: HeroInfo(hero: widget.hero, compact: true))),
      if (hubs.error != null)
        Positioned(
          left: D.rootX,
          top: 560,
          child: Message(
            icon: 'warning',
            title: t('error.server', {'server': session.serverName ?? ''}),
            body: t('error.serverHint'),
            children: [Button(icon: 'restart', label: t('action.retry'), autofocus: true, onSelect: hubs.reload)],
          ),
        ),
      Positioned(
        top: 506,
        left: 168,
        right: 0,
        bottom: 0,
        child: Shelf(
          inset: 24,
          children: [
            for (final (i, hub) in rows.indexed)
              TileRow(
                key: ValueKey(hub.id),
                title: hubTitle(hub),
                items: hub.items,
                shape: hub.type == Kind.episode ? TileShape.wide : TileShape.poster,
                group: 'hub-${hub.id}',
                autofocus: i == 0,
                onFocus: (item) => widget.hero.show(item, neighbours(hub.items, item)),
                onSelect: open,
              ),
          ],
        ),
      ),
    ]);
  }
}

enum _Panel { sort, filter }

class _Titles extends StatefulWidget {
  const _Titles({super.key, required this.section, required this.title, required this.type, required this.state, required this.update});
  final String section, title;
  final LibraryKind type;
  final LibraryState state;
  final void Function({LibraryView? view, TitleQuery? query}) update;

  @override
  State<_Titles> createState() => _TitlesState();
}

class _TitlesState extends State<_Titles> {
  int? total;
  bool pending = false;
  _Panel? panel;
  late final Load<int> all = Load(() => session.provider.titles(widget.section, const TitleQuery(), const PageRange(0, 0)).then((p) => p.total), reload: false)
    ..addListener(_changed);
  Load<List<({String key, int start})>>? letters;
  String? _lettersKey;
  final _grid = GridController();

  TitleQuery get query => widget.state.query;
  Map<FilterField, String> get filters => query.filters;
  bool get filtered => filters.isNotEmpty || query.unwatched;

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _syncLetters();
  }

  @override
  void didUpdateWidget(_Titles old) {
    super.didUpdateWidget(old);
    _syncLetters();
  }

  @override
  void dispose() {
    all.dispose();
    letters?.dispose();
    super.dispose();
  }

  // Title sort maps each A–Z character to its first item index.
  void _syncLetters() {
    final key = query.sort == Sort.title ? '${widget.section}/${query.unwatched}/${_queryKey(TitleQuery(filters: filters))}' : null;
    if (key == _lettersKey) return;
    _lettersKey = key;
    letters?.dispose();
    letters = null;
    if (key == null) return;
    final q = TitleQuery(unwatched: query.unwatched, filters: filters);
    letters = Load(() async {
      var at = 0;
      return [
        for (final l in await session.provider.letters(widget.section, q)) (key: l.key, start: (at += l.size) - l.size),
      ];
    }, reload: query.unwatched)
      ..addListener(_changed);
  }

  String _noun(int n) => t(widget.type == LibraryKind.show ? 'count.shows' : 'count.movies', {'n': n});

  String get _count {
    if (pending) return t('library.updating');
    final n = total;
    if (n == null) return '';
    final a = all.value;
    return filtered && a != null ? t('count.of', {'shown': n, 'total': _noun(a)}) : _noun(n);
  }

  void _setQuery({Sort? sort, bool? unwatched, Map<FilterField, String>? filters}) =>
      widget.update(query: TitleQuery(sort: sort ?? query.sort, unwatched: unwatched ?? query.unwatched, filters: filters ?? this.filters));

  @override
  Widget build(BuildContext context) {
    final az = letters?.value;
    final set = filters.length;
    return Stack(children: [
      Positioned(
        left: D.rootX,
        right: D.safeX,
        top: 240,
        child: Row(children: [
          Chip(icon: 'sort', label: t('library.sort'), value: _sorts.where((s) => s.value == query.sort).firstOrNull?.label, group: 'tools', onSelect: () => setState(() => panel = _Panel.sort)),
          const SizedBox(width: 14),
          _FilterChip(filters: filters, section: widget.section, fallback: set > 1 ? '$set' : null, onSelect: () => setState(() => panel = _Panel.filter)),
          const SizedBox(width: 14),
          Chip(
            label: t('library.show'),
            value: query.unwatched ? t('library.unwatched') : t('library.all'),
            on: query.unwatched,
            group: 'tools',
            onSelect: () => _setQuery(unwatched: !query.unwatched),
          ),
          const Spacer(),
          OrielText(_count, style: inter(T.caption, color: C.ink3, features: const [FontFeature.tabularFigures()])),
        ]),
      ),
      Positioned(
        left: D.rootX - 24,
        top: 308,
        width: 1488,
        bottom: 0,
        child: Grid(
          listKey: '${widget.section}/${_queryKey(query)}',
          load: (start, size) => session.provider.titles(widget.section, query, PageRange(start, size)),
          showRating: query.sort == Sort.rating,
          onSelect: open,
          onTotal: (n) => setState(() => total = n),
          onPending: (p) => setState(() => pending = p),
          controller: _grid,
          empty: filtered
              ? Message(icon: 'filter', title: t('library.emptyFiltered', {'library': widget.title}), children: [
                  Button(icon: 'restart', label: t('action.clearFilters'), autofocus: true, onSelect: () => _setQuery(filters: const {}, unwatched: false)),
                ])
              : Message(icon: 'movie', title: t('library.empty', {'library': widget.title})),
        ),
      ),
      if (query.sort == Sort.title && az != null && az.isNotEmpty)
        Positioned(
          left: 1736,
          top: 332,
          width: 64,
          height: 660,
          child: _Letters(letters: az, onJump: _grid.jumpTo),
        ),
      if (panel == _Panel.sort)
        Panel<Sort>(
          title: t('library.sort'),
          options: [for (final s in _sorts) PanelOption(label: s.label, value: s.value)],
          selected: query.sort,
          onChoose: (sort) {
            setState(() => panel = null);
            _setQuery(sort: sort);
          },
          onClose: () => setState(() => panel = null),
        ),
      if (panel == _Panel.filter)
        _FilterPanel(
          section: widget.section,
          type: widget.type,
          filters: filters,
          matches: total,
          onChange: (next) => _setQuery(filters: next),
          onClose: () => setState(() => panel = null),
        ),
    ]);
  }
}

Future<String> _valueTitle(String section, FilterField field, String key) async {
  final fixed = _fields.where((f) => f.id == field).firstOrNull?.values?.where((v) => v.key == key).firstOrNull;
  if (fixed != null || field == FilterField.hdr) return fixed?.title ?? key;
  final values = await session.provider.filterValues(section, field).catchError((Object _) => <Choice>[]);
  return values.where((v) => v.key == key).firstOrNull?.title ?? key;
}

/// Filter chip naming the one set filter's value, or how many are set.
class _FilterChip extends StatefulWidget {
  const _FilterChip({required this.filters, required this.section, this.fallback, required this.onSelect});
  final Map<FilterField, String> filters;
  final String section;
  final String? fallback;
  final void Function() onSelect;

  @override
  State<_FilterChip> createState() => _FilterChipState();
}

class _FilterChipState extends State<_FilterChip> {
  String? title, _for;

  MapEntry<FilterField, String>? get only => widget.filters.length == 1 ? widget.filters.entries.first : null;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_FilterChip old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final o = only;
    final key = o == null ? null : '${widget.section}/${o.key.name}=${o.value}';
    if (key == _for) return;
    _for = key;
    title = null;
    if (o != null) {
      _valueTitle(widget.section, o.key, o.value).then((v) {
        if (mounted && _for == key) setState(() => title = v);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = only;
    return Chip(
      icon: 'filter',
      label: t('library.filter'),
      value: o != null ? (title ?? '') : widget.fallback,
      on: widget.filters.isNotEmpty,
      group: 'tools',
      onSelect: widget.onSelect,
    );
  }
}

sealed class _FilterAction {
  const _FilterAction();
}

class _ClearFilters extends _FilterAction {
  const _ClearFilters();
}

class _OpenField extends _FilterAction {
  const _OpenField(this.field);
  final FilterField field;

  @override
  bool operator ==(Object other) => other is _OpenField && other.field == field;

  @override
  int get hashCode => field.hashCode;
}

class _SetFilterValue extends _FilterAction {
  const _SetFilterValue(this.key);
  final String? key;

  @override
  bool operator ==(Object other) => other is _SetFilterValue && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// Filter fields with their current values; choosing a field lists its
/// values. One panel steps between the two, so closing it returns focus to
/// the Filter chip, and the field list focuses the field just edited.
class _FilterPanel extends StatefulWidget {
  const _FilterPanel({required this.section, required this.type, required this.filters, this.matches, required this.onChange, required this.onClose});
  final String section;
  final LibraryKind type;
  final Map<FilterField, String> filters;
  final int? matches;
  final void Function(Map<FilterField, String> filters) onChange;
  final void Function() onClose;

  @override
  State<_FilterPanel> createState() => _FilterPanelState();
}

class _FilterPanelState extends State<_FilterPanel> {
  _Field? field;
  FilterField? edited;
  Map<FilterField, String> titles = {};
  String? _titlesFor;
  List<Choice>? values;

  List<_Field> get fields => _fields
      .where((f) =>
          (!f.movieOnly || widget.type == LibraryKind.movie) &&
          (!f.hdr || session.provider.features.hdrFilter) &&
          (!f.contentRating || session.provider.features.contentRatingFilter))
      .toList();

  @override
  void initState() {
    super.initState();
    _loadTitles();
  }

  @override
  void didUpdateWidget(_FilterPanel old) {
    super.didUpdateWidget(old);
    _loadTitles();
  }

  void _loadTitles() {
    final key = '${widget.section}/${_queryKey(TitleQuery(filters: widget.filters))}';
    if (key == _titlesFor) return;
    _titlesFor = key;
    Future.wait(widget.filters.entries.map((e) async => MapEntry(e.key, await _valueTitle(widget.section, e.key, e.value)))).then((list) {
      if (mounted && _titlesFor == key) setState(() => titles = Map.fromEntries(list));
    });
  }

  void _open(_Field f) {
    setState(() {
      field = f;
      values = null;
    });
    final load = f.values != null || f.id == FilterField.hdr ? Future.value(f.values ?? const <Choice>[]) : session.provider.filterValues(widget.section, f.id).catchError((Object _) => <Choice>[]);
    load.then((v) {
      if (mounted && field == f) setState(() => values = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final f = field;
    final options = f == null
        ? [
            if (widget.filters.isNotEmpty) PanelOption<_FilterAction>(label: t('action.clearFilters'), value: const _ClearFilters(), icon: 'restart'),
            for (final x in fields) PanelOption<_FilterAction>(label: x.label, value: _OpenField(x.id), current: titles[x.id] ?? t('filter.any')),
          ]
        : [
            PanelOption<_FilterAction>(label: f.id == FilterField.genre ? t('filter.anyGenre') : t('filter.any'), value: const _SetFilterValue(null)),
            for (final v in values ?? const <Choice>[]) PanelOption<_FilterAction>(label: v.title, value: _SetFilterValue(v.key)),
          ];
    return Panel<_FilterAction>(
      title: f?.label ?? t('library.filter'),
      hint: widget.matches != null ? t('filter.match', {'n': widget.matches!}) : null,
      options: options,
      selected: f != null ? _SetFilterValue(widget.filters[f.id]) : null,
      focus: f == null && edited != null ? _OpenField(edited!) : null,
      onChoose: (action) {
        switch (action) {
          case _ClearFilters():
            widget.onChange(const {});
          case _OpenField(:final field):
            edited = field;
            _open(_fields.firstWhere((x) => x.id == field));
          case _SetFilterValue(:final key):
            final active = f;
            if (active == null) return;
            final next = {...widget.filters};
            if (key != null) {
              next[active.id] = key;
            } else {
              next.remove(active.id);
            }
            widget.onChange(next);
            setState(() => field = null);
        }
      },
      onClose: () => f != null ? setState(() => field = null) : widget.onClose(),
    );
  }
}

/// A–Z strip beside the grid; it scrolls to keep the focused character in view.
class _Letters extends StatefulWidget {
  const _Letters({required this.letters, required this.onJump});
  final List<({String key, int start})> letters;
  final void Function(int index) onJump;

  @override
  State<_Letters> createState() => _LettersState();
}

class _LettersState extends State<_Letters> {
  final _entries = <int, FocusEntry>{};

  @override
  void didUpdateWidget(_Letters old) {
    super.didUpdateWidget(old);
    _entries.removeWhere((i, _) => i >= widget.letters.length);
  }

  // Up and Down stay in the strip; Left returns to the poster focused last.
  bool _arrow(int i, Direction d) {
    if (d == Direction.left) return nav.focusGroup('grid');
    if (d == Direction.up || d == Direction.down) {
      final next = _entries[d == Direction.up ? i - 1 : i + 1];
      if (next != null) nav.focusOn(next);
    }
    return true;
  }

  void _reveal(int i) {
    final e = _entries[i];
    if (e == null || !e.connected) return;
    Scrollable.ensureVisible(e.context, alignment: 0.5, duration: AppTheme.of(context).move, curve: ease);
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (i, l) in widget.letters.indexed)
            Focusable(
              onEntry: (e) => _entries[i] = e,
              options: FocusOptions(
                group: 'az',
                area: 'az',
                label: l.key,
                onFocus: () => _reveal(i),
                onArrow: (d) => _arrow(i, d),
                onSelect: () => widget.onJump(l.start),
              ),
              builder: (context, focused) => Container(
                width: 52,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: focused ? AppTheme.of(context).accent : null, borderRadius: BorderRadius.circular(22)),
                child: OrielText(l.key, style: inter(22, weight: FontWeight.w700, color: focused ? C.accentText : C.ink3)),
              ),
            ),
        ]),
      );
}
