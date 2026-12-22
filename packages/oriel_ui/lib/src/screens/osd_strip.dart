// The strip under the player controls: the
// playing item's chapters and its play queue, a page each.

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../data.dart';
import '../format.dart';
import '../frame.dart';
import '../i18n.dart';
import '../nav.dart';
import '../player/chapters.dart';
import '../player/playback.dart';
import '../player/queue.dart';
import '../session.dart';
import '../spoilers.dart';
import '../theme.dart';
import '../widgets/text.dart';
import '../widgets/tile.dart';

enum StripPage { chapters, queue }

// Cards are 304 px wide with 24 px between them; five fit the panel.
const _pitch = 328.0;
const _shown = 5;

const _white = Color(0xffffffff);
Color _alpha(double a) => _white.withValues(alpha: a);

/// Show or movie title of a queue entry.
String entryTitle(Item m) => clean(m.kind == Kind.episode ? m.show?.title : m.title);

/// An episode's number & title, or a movie's year & length; with [left],
/// the number or year & the time left.
String entryLine(Item m, [bool left = false]) {
  final episode = m.kind == Kind.episode;
  final parts = left
      ? [episode ? episodeCode(m) : '${m.year ?? ''}', remaining(m)]
      : episode
          ? [episodeCode(m), clean(episodeTitle(m))]
          : ['${m.year ?? ''}', duration(m.duration)];
  return parts.where((s) => s.isNotEmpty).join(' · ');
}

/// A 16:9 picture of an entry: an episode's still, a movie's backdrop.
ArtRef? still(Item m) => m.kind == Kind.episode ? m.art.image : (m.art.backdrop ?? m.art.image);

/// One page of chapters or queue entries under its name. It opens on the
/// current chapter or the playing entry; Left and Right move along it, Up
/// and Down change page, and Up from the first page or Back closes it.
class Strip extends StatefulWidget {
  const Strip({super.key, required this.page, required this.pages, required this.onPage, required this.onClose});
  final StripPage page;
  final List<StripPage> pages;
  final void Function(StripPage page) onPage;
  final void Function() onClose;

  @override
  State<Strip> createState() => _StripState();
}

class _StripState extends State<Strip> {
  final _cards = <String, FocusEntry>{};
  int first = 0;
  // The focused card's key and index; entries loaded before the window move
  // it along, and the strip keeps it where it is on screen.
  String? _focusedKey;
  int _focusedAt = 0;
  bool _opened = false;
  int _chapter = -1;
  String? _playbackId;

  Playback? get _p => player.current;

  int get _at => widget.pages.indexOf(widget.page);

  List<String> _keys = const [];

  int _clampFirst(int value) {
    final q = widget.page == StripPage.queue ? player.queue : null;
    final count = _keys.length + (q != null && moreAfter(q) ? 1 : 0);
    return value.clamp(0, (count - _shown).clamp(0, 1 << 30));
  }

  @override
  void initState() {
    super.initState();
    appState.addListener(_onAppState);
    player.addListener(_onPlayer);
    _sync();
  }

  @override
  void dispose() {
    appState.removeListener(_onAppState);
    player.removeListener(_onPlayer);
    super.dispose();
  }

  void _onAppState() {
    if (widget.page != StripPage.chapters) return;
    final p = _p;
    if (p == null) return;
    final now = currentChapter(p.chapters, appState.value.player.time);
    if (now == _chapter) return;
    _chapter = now;
    if (mounted) setState(() {});
  }

  void _onPlayer() {
    _sync();
    if (mounted) setState(() {});
  }

  void _sync() {
    final p = _p;
    if (p == null) {
      _keys = const [];
      first = 0;
      return;
    }
    if (widget.page == StripPage.chapters) {
      if (_playbackId != null && _playbackId != p.id) {
        _opened = false;
        _focusedKey = null;
        _focusedAt = 0;
        _cards.clear();
      }
      _playbackId = p.id;
      final now = currentChapter(p.chapters, appState.value.player.time);
      _chapter = now;
      _keys = [for (final c in p.chapters) 'c${c.n}'];
      first = _clampFirst(first);
      _open(now.clamp(0, 1 << 30));
      return;
    }
    _playbackId = p.id;
    final q = player.queue;
    if (q == null) {
      _keys = const [];
      first = 0;
      return;
    }
    final playingAt = q.entries.indexWhere((e) => e.entry == p.entry);
    _keys = [for (final e in q.entries) e.entry];
    // Entries loaded before the window move the focused card along.
    final fk = _focusedKey;
    if (fk != null) {
      final i = _keys.indexOf(fk);
      if (i >= 0 && i != _focusedAt) {
        first = _clampFirst(first + i - _focusedAt);
        _focusedAt = i;
      }
    }
    first = _clampFirst(first);
    _open(playingAt.clamp(0, 1 << 30));
  }

  bool _arrow(String key, Direction d) {
    switch (d) {
      case Direction.left || Direction.right:
        final i = _keys.indexOf(key) + (d == Direction.left ? -1 : 1);
        final to = i >= 0 && i < _keys.length ? _cards[_keys[i]] : null;
        if (to != null && to.connected) nav.focusOn(to);
      case Direction.up:
        if (_at > 0) {
          widget.onPage(widget.pages[_at - 1]);
        } else {
          widget.onClose();
        }
      case Direction.down:
        if (_at + 1 < widget.pages.length) widget.onPage(widget.pages[_at + 1]);
    }
    return true;
  }

  // Keep the focused card in view with one card of context on either side.
  void _place(int i) => setState(() => first = _clampFirst(i <= first ? i - 1 : (i >= first + _shown - 1 ? i - _shown + 2 : first)));

  // Open on card [i] once it has mounted.
  void _open(int i) {
    if (_opened || _keys.isEmpty) return;
    _opened = true;
    first = _clampFirst(i - 1);
    afterFrame(() {
      final e = i < _keys.length ? _cards[_keys[i]] : null;
      if (mounted && e != null && e.connected) nav.focusOn(e);
    });
  }

  Widget _card(String key, int i, {required void Function() onSelect, void Function()? onFocus, required Widget pic, required String title, required String line}) =>
      Focusable(
        key: ValueKey(key),
        onEntry: (e) => _cards[key] = e,
        options: FocusOptions(
          group: 'osd-strip',
          label: title,
          onSelect: onSelect,
          onArrow: (d) => _arrow(key, d),
          onFocus: () {
            _focusedKey = key;
            _focusedAt = _keys.indexOf(key);
            _place(_focusedAt);
            onFocus?.call();
          },
        ),
        builder: (context, focused) {
          final theme = AppTheme.of(context);
          final content = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Ring(
              on: focused,
              radius: 10,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(width: 304, height: 171, child: ColoredBox(color: const Color(0xff2a2f3a), child: pic)),
              ),
            ),
            const SizedBox(height: 14),
            OrielText(title, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(24, weight: w650, height: 1.35)),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: OrielText(line, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(T.fsMeta, color: _alpha(0.75), height: 1.35)),
            ),
          ]);
          return SizedBox(
            width: 304,
            child: theme.reduceMotion
                ? content
                : AnimatedScale(
                    scale: focused ? theme.zoom : 1,
                    duration: fast,
                    curve: ease,
                    alignment: Alignment.bottomCenter,
                    child: content,
                  ),
          );
        },
      );

  Widget _tag(String text, {bool soft = false}) => Positioned(
        left: 10,
        top: 10,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 10),
          decoration: BoxDecoration(color: soft ? const Color(0xbf000000) : _white, borderRadius: BorderRadius.circular(6)),
          child: OrielText(text.toUpperCase(), style: inter(16, weight: w750, letterSpacing: 0.64, color: soft ? _white : const Color(0xff000000))),
        ),
      );

  Widget _num(String text) => Center(child: OrielText(text, style: inter(44, weight: w750, color: _alpha(0.35))));

  Widget _image(ArtRef? path, Item item, Widget fallback) =>
      path == null ? fallback : NetImage(session.provider.image(path, 304, 171, blur: hidden(item)), fallback: fallback);

  @override
  Widget build(BuildContext context) => BackHandler(onBack: widget.onClose, child: widget.page == StripPage.chapters ? _chapters() : _queue());

  Widget _chapters() {
    final p = _p;
    if (p == null) return const SizedBox.shrink();
    final now = currentChapter(p.chapters, appState.value.player.time);
    final total = p.chapters.length;
    final start = (first - 2).clamp(0, total);
    final end = (first + _shown + 2).clamp(0, total);
    _cards.removeWhere((_, e) => !e.connected);
    return _layout(
      t('player.position', {'n': (now + 1).clamp(1, 1 << 30), 'total': total}),
      [
        for (var i = start; i < end; i++)
          () {
            final c = p.chapters[i];
            return Positioned(
              key: ValueKey('c${c.n}'),
              left: i * _pitch,
              top: 0,
              child: _card(
                'c${c.n}',
                i,
                onSelect: () {
                  player.seekTo(c.start);
                  widget.onClose();
                },
                pic: Stack(fit: StackFit.expand, children: [
                  _image(c.thumb, p.item, _num('${c.n}')),
                  if (i == now) _tag(t('player.now')),
                ]),
                title: episodeText(p.item, c.title) ?? t('player.chapter', {'n': c.n}),
                line: clock(c.start),
              ),
            );
          }(),
      ],
    );
  }

  Widget _queue() {
    final p = _p;
    final q = player.queue;
    if (p == null || q == null) return const SizedBox.shrink();
    final playingAt = q.entries.indexWhere((e) => e.entry == p.entry);
    final n = position(q, p.entry);
    final count = n == null
        ? (q.shuffled ? t('player.shuffled') : null)
        : t(q.shuffled ? 'player.shuffledAt' : 'player.position', {'n': n, 'total': q.total});
    // Load more of the queue as focus nears either end of the loaded window.
    void near(int i) {
      final cur = player.queue;
      if (cur == null || cur.entries.isEmpty) return;
      if (i >= cur.entries.length - 4 && moreAfter(cur)) player.loadAround(cur.entries.last.entry);
      if (i <= 3 && moreBefore(cur)) player.loadAround(cur.entries.first.entry);
    }

    final total = q.entries.length;
    final start = (first - 2).clamp(0, total);
    final end = (first + _shown + 2).clamp(0, total);
    _cards.removeWhere((_, e) => !e.connected);
    return _layout(count, [
      for (var i = start; i < end; i++)
        () {
          final e = q.entries[i];
          final m = e.item;
          final playing = e.entry == p.entry;
          final share = !playing && (m.position ?? 0) > 0 && (m.duration ?? 0) > 0 ? m.position! / m.duration! : 0.0;
          return Positioned(
            key: ValueKey(e.entry),
            left: i * _pitch,
            top: 0,
            child: _card(
              e.entry,
              i,
              onSelect: () => playing ? widget.onClose() : player.playEntry(e),
              onFocus: () => near(_keys.indexOf(e.entry)),
              pic: Stack(fit: StackFit.expand, children: [
                _image(still(m), m, _num(m.kind == Kind.episode ? 'E${m.number ?? ''}' : '')),
                if (playing) _tag(t('player.playing')),
                if (playingAt >= 0 && i == playingAt + 1) _tag(t('player.nextTag'), soft: true),
                if (playing)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 6,
                    child: ValueListenableBuilder<AppState>(
                      valueListenable: appState,
                      builder: (_, s, _) {
                        final k = s.player;
                        final live = (k.duration ?? 0) > 0 ? (k.time / k.duration!).clamp(0.0, 1.0) : 0.0;
                        if (live <= 0) return const SizedBox.shrink();
                        return ColoredBox(
                          color: _alpha(0.3),
                          child: FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: live, child: const ColoredBox(color: _white)),
                        );
                      },
                    ),
                  )
                else if (share > 0)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 6,
                    child: ColoredBox(
                      color: _alpha(0.3),
                      child: FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: share.clamp(0, 1).toDouble(), child: const ColoredBox(color: _white)),
                    ),
                  ),
              ]),
              title: entryTitle(m),
              line: entryLine(m, !playing && (m.position ?? 0) > 0),
            ),
          );
        }(),
      if (moreAfter(q) && total >= start && total < first + _shown + 2)
        Positioned(
          key: const ValueKey('more'),
          left: total * _pitch,
          top: 0,
          child: SizedBox(
            width: 304,
            child: ClipRRect(borderRadius: BorderRadius.circular(10), child: SizedBox(height: 171, child: ColoredBox(color: _alpha(0.12)))),
          ),
        ),
    ]);
  }

  Widget _layout(String? count, List<Widget> cards) => Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            OrielText(t(widget.page == StripPage.chapters ? 'player.chapters' : 'player.queue'), style: inter(T.fsMeta, weight: FontWeight.w700)),
            if (count != null) ...[
              const SizedBox(width: 10),
              OrielText(count, style: inter(T.fsMeta, weight: FontWeight.w600, color: _alpha(0.6))),
            ],
          ]),
          const SizedBox(height: 22),
          SizedBox(
            height: 171 + 14 + 33 + 2 + 30,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: -first * _pitch),
              duration: AppTheme.of(context).move,
              curve: ease,
              builder: (_, x, child) => Transform.translate(offset: Offset(x, 0), child: child),
              child: Stack(clipBehavior: Clip.none, children: cards),
            ),
          ),
        ]),
      );
}
