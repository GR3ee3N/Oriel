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
    _removeKeys = onKey((key) {
      final d = key.digit;
      if (nav.activeScope.value != _scope || d == null) return false;
      _type(d);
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
    if (q.isEmpty) {
      return setState(() {
        searching = false;
        error = null;
        results = null;
      });
    }
    setState(() {
      searching = true;
      error = null;
    });
    try {
      final rows = await session.provider.search(q);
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
    return i < 0 ? _order.length : i;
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
      Positioned(left: D.rootX, top: 72, child: PageHead(title: t('nav.search'))),
      Positioned(left: D.rootX, top: 200, width: keyboardWidth, child: _keyboard()),
      ?note,
      Positioned(
        top: 176,
        left: 756,
        right: 0,
        bottom: 0,
        child: Shelf(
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
      ),
      const Positioned(right: D.safeX, top: 64, child: Clock()),
      const Positioned.fill(child: Rail()),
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

  Widget _keyboard() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        KeyField(icon: 'search', text: query, placeholder: t('search.placeholder')),
        const SizedBox(height: 20),
        KeyGrid(keys: [
          for (final k in _keys.split('')) KeyCap(k, () => _type(k), autofocus: k == 'a'),
          KeyCap(t('search.space'), () => _type(' '), wide: true),
          KeyCap(t('search.delete'), () => _type('del'), wide: true),
          KeyCap(t('search.clear'), () => _type('clear'), wide: true),
        ]),
      ]);
}
