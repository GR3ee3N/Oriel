// Search: an on-screen keyboard at
// the left, result rows beside it. Typed searches wait for a pause.

import 'dart:async';

import 'package:oriel_media/oriel_media.dart' as media show Row;

import '../ui.dart';
import 'library.dart';

const _keys = 'abcdefghijklmnopqrstuvwxyz1234567890';
const _groups = {'movie': 'search.movies', 'show': 'search.shows', 'episode': 'search.episodes', 'collection': 'search.collections'};
const _order = ['movie', 'show', 'episode', 'collection'];

class Search extends StatefulWidget {
  const Search({super.key});

  @override
  State<Search> createState() => _SearchState();
}

class _SearchState extends State<Search> {
  String query = '', settled = '';
  Timer? _timer;
  List<media.Row>? results;
  Object? error;
  bool searching = false;
  int _request = 0;
  late final void Function() _removeKeys;
  String _scope = 'main';

  @override
  void initState() {
    super.initState();
    dataVersion.addListener(_reload);
    // The remote's number keys type while Search is the active screen.
    _removeKeys = onKey((action) {
      if (nav.activeScope.value != _scope || !isDigit(action)) return false;
      _type(action);
      return true;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = Scope.of(context);
  }

  @override
  void dispose() {
    _timer?.cancel();
    dataVersion.removeListener(_reload);
    _removeKeys();
    super.dispose();
  }

  // Delete removes the last character, including one outside the BMP.
  void _type(String k) {
    setState(() {
      if (k == 'del') {
        final runes = query.runes.toList();
        query = runes.isEmpty ? '' : String.fromCharCodes(runes.take(runes.length - 1));
      } else if (k == 'clear') {
        query = '';
      } else {
        query += k;
      }
    });
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 400), () => _settle(query.trim()));
  }

  void _settle(String q) {
    if (!mounted || q == settled) return;
    setState(() => settled = q);
    _search();
  }

  void _reload() {
    if (settled.isNotEmpty) _search();
  }

  Future<void> _search() async {
    final q = settled;
    final n = ++_request;
    if (q.isEmpty) return setState(() => error = null);
    setState(() {
      searching = true;
      error = null;
    });
    try {
      final rows = await provider().search(q);
      rows.sort((a, b) => _rank(a.type).compareTo(_rank(b.type)));
      if (n != _request || !mounted) return;
      setState(() {
        results = rows;
        searching = false;
      });
    } catch (e) {
      log('search: $e');
      if (n != _request || !mounted) return;
      setState(() {
        error = e;
        searching = false;
      });
    }
  }

  int _rank(String type) {
    final i = _order.indexOf(type);
    return i < 0 ? -1 : i;
  }

  @override
  Widget build(BuildContext context) {
    final server = session.serverName ?? '';
    final ready = !searching && error == null && results != null && _request > 0;
    Widget? note;
    if (settled.isEmpty) {
      note = _note(t('search.hint', {'server': server}));
    } else if (error != null) {
      note = _note(t('search.failed'), Button(icon: 'restart', label: t('action.retry'), onSelect: _search));
    } else if (ready && results!.isEmpty) {
      note = _note(t('search.none', {'server': server, 'query': settled}));
    }
    final rows = settled.isEmpty || error != null ? const <media.Row>[] : (results ?? const <media.Row>[]);
    return Stack(children: [
      const Positioned.fill(child: ScreenBg()),
      PageHead(title: t('nav.search')),
      Positioned(left: D.rootX, top: 200, width: 520, child: _keyboard()),
      ?note,
      Shelf(
        top: 176,
        left: 756,
        inset: 24,
        children: [
          for (final hub in rows)
            TileRow(
              key: ValueKey('${hub.type}/${hub.id}'),
              title: _groups[hub.type] != null ? t(_groups[hub.type]!) : hubTitle(hub),
              items: hub.items,
              shape: hub.type == 'episode' ? TileShape.wide : TileShape.poster,
              group: 'results-${hub.type}',
              lines: hub.type == 'episode'
                  ? (e) => (clean(e.show?.title), [episodeCode(e), clean(episodeTitle(e))].where((s) => s.isNotEmpty).join(' · '))
                  : null,
              onSelect: open,
            ),
        ],
      ),
      const Status(),
      const Rail(),
    ]);
  }

  Widget _note(String title, [Widget? action]) => Positioned(
        left: 780,
        top: 200,
        width: 900,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: inter(T.heading, weight: w650, height: 1.2)),
          if (action != null) Padding(padding: const EdgeInsets.only(top: 32), child: action),
        ]),
      );

  Widget _keyboard() {
    const gap = 10.0;
    const unit = (520 - 5 * gap) / 6;
    Widget key(String k, String label, {bool wide = false}) => Focusable(
          options: FocusOptions(group: 'keyboard', area: 'keyboard', autofocus: k == 'a', label: label, onSelect: () => _type(k)),
          builder: (context, focused) => ValueListenableBuilder(
            valueListenable: accent,
            builder: (_, a, _) => Container(
              width: wide ? unit * 2 + gap : unit,
              height: 64,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: focused ? a : C.surface, borderRadius: BorderRadius.circular(12)),
              child: Text(
                wide ? label : label.toUpperCase(),
                style: inter(wide ? T.caption : T.body, weight: FontWeight.w600, color: focused ? C.accentText : C.ink2),
              ),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        height: 72,
        padding: const EdgeInsets.symmetric(horizontal: 22),
        decoration: BoxDecoration(color: C.surface, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          const Icon('search', color: C.ink3),
          const SizedBox(width: 14),
          if (query.isEmpty)
            Text(t('search.placeholder'), style: inter(T.body, weight: FontWeight.w500, color: C.ink3))
          else
            // A query wider than the field loses its start, keeping the newest characters beside the caret.
            Flexible(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true,
                physics: const NeverScrollableScrollPhysics(),
                child: Text(query, maxLines: 1, softWrap: false, style: inter(T.body, weight: FontWeight.w600)),
              ),
            ),
          const SizedBox(width: 14),
          Transform.translate(
            offset: const Offset(-10, 0),
            child: ValueListenableBuilder(valueListenable: accent, builder: (_, a, _) => Container(width: 3, height: 34, color: a)),
          ),
        ]),
      ),
      const SizedBox(height: 20),
      Wrap(spacing: gap, runSpacing: gap, children: [
        for (final k in _keys.split('')) key(k, k),
        key(' ', t('search.space'), wide: true),
        key('del', t('search.delete'), wide: true),
        key('clear', t('search.clear'), wide: true),
      ]),
    ]);
  }
}
