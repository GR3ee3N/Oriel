// The player controls over Kodi's video.
// Over video only black, white and opaque colours blend correctly. Keys open
// the full controls. Playback prompts open a corner card, which an arrow key
// expands to the full controls. Down from the controls opens a strip with
// the playing item's chapters and its play queue.

import 'dart:async';

import '../ui.dart';
import '../widgets/menu.dart';
import 'osd_strip.dart';

/// Idle time before the controls hide; not while paused, scrubbing, in a
/// menu or showing a prompt.
const _hideAfter = Duration(seconds: 5);

// Scrub steps in seconds, growing while an arrow is held.
const _steps = [10, 10, 10, 30, 30, 60, 60, 120];

/// Hide the controls and dismiss any prompt, including Up next autoplay.
void osdBack() {
  if (prompt.value != null) dismissPrompt();
  bridge.send('osd-off');
}

const _white = Color(0xffffffff);
Color _alpha(double a) => _white.withValues(alpha: a);

class Osd extends StatefulWidget {
  const Osd({super.key});

  @override
  State<Osd> createState() => _OsdState();
}

class _OsdState extends State<Osd> {
  late final Listenable _watched = Listenable.merge([appState, player, prompt, introIn, nextIn, nextShare, nextTimed, accent]);
  bool expanded = false;
  double? target;
  Frame? thumb;
  String? menu;
  StripPage? strip;
  // The control Down opened the strip from, where focus returns.
  FocusEntry? _stripFrom;
  int _held = 0;
  DateTime _lastArrow = DateTime(0);
  late final void Function() _removeKey;
  Timer? _hideTimer;
  Object? _idleKey;
  bool _wasOsd = false;
  // The page stays blank after a prompt closes until Kodi hides it, so the
  // full controls don't flash.
  Prompt? _lastPrompt;
  bool _going = false;

  @override
  void initState() {
    super.initState();
    _watched.addListener(_changed);
    // Any key restarts the hide timer.
    _removeKey = onKey((_) {
      if (appState.value.mode == Mode.osd) _arm(force: true);
      return false;
    });
    _changed(notify: false);
  }

  @override
  void dispose() {
    _watched.removeListener(_changed);
    _removeKey();
    _hideTimer?.cancel();
    super.dispose();
  }

  void _changed({bool notify = true}) {
    final s = appState.value;
    final osd = s.mode == Mode.osd;
    // Leaving the controls resets what they had open.
    if (!osd && _wasOsd) {
      expanded = false;
      target = null;
      menu = null;
      strip = null;
    }
    final shown = osd || _wasOsd;
    _wasOsd = osd;
    _follow();
    // Hidden controls build nothing; they build again as they show.
    if (notify && mounted && shown) setState(() {});
  }

  void _follow() {
    final now = prompt.value;
    final was = _going;
    if (appState.value.mode != Mode.osd || now != null) {
      _going = false;
    } else {
      _going = _going || (_lastPrompt != null && !expanded);
    }
    _lastPrompt = now;
    if (_going && !was) bridge.send('osd-off');
    _arm();
  }

  void _arm({bool force = false}) {
    final s = appState.value;
    final idle = s.mode == Mode.osd && s.player.state == PlayerState.playing && menu == null && strip == null && target == null && prompt.value == null;
    final key = (s.mode, s.player.state, menu, strip, target, prompt.value);
    if (!force && key == _idleKey) return;
    _idleKey = key;
    _hideTimer?.cancel();
    if (idle) _hideTimer = Timer(_hideAfter, () => bridge.send('osd-off'));
  }

  void _set(void Function() f) {
    setState(f);
    _follow();
  }

  double get _length => appState.value.player.duration ?? (player.current?.item.duration ?? 0) / 1000;

  bool _scrub(Direction d) {
    if (d != Direction.left && d != Direction.right) return false;
    final now = DateTime.now();
    _held = now.difference(_lastArrow).inMilliseconds < 400 ? _held + 1 : 0;
    _lastArrow = now;
    final step = _steps[_held.clamp(0, _steps.length - 1)] * (d == Direction.left ? -1 : 1);
    final at = ((target ?? appState.value.player.time) + step).clamp(0, (_length - 1).clamp(0, double.infinity)).toDouble();
    _set(() => target = at);
    // Previews would show unwatched scenes.
    if (hidden(player.current?.item)) {
      setState(() => thumb = null);
      return true;
    }
    thumbs().then((b) {
      if (mounted && target == at) setState(() => thumb = b?.frameAt(at));
    });
    return true;
  }

  void _commitScrub() {
    final at = target;
    if (at == null) return;
    seekTo(at);
    _set(() => target = null);
  }

  List<StripPage> get _pages {
    final p = player.current;
    return [
      if (p != null && p.chapters.isNotEmpty) StripPage.chapters,
      if ((player.queue?.total ?? 0) > 1) StripPage.queue,
    ];
  }

  bool _openStrip(FocusEntry from) {
    final first = _pages.firstOrNull;
    if (first == null) return false;
    _stripFrom = from;
    _set(() => strip = first);
    return true;
  }

  // Focus goes back before the strip's cards leave, so it doesn't fall to
  // the first control.
  void _closeStrip() {
    final from = _stripFrom;
    if (from != null && from.connected) nav.focusOn(from);
    _set(() => strip = null);
  }

  FocusOptions _control(String label, void Function() onSelect, {bool autofocus = false}) => FocusOptions(
        scope: 'osd',
        group: 'osd-buttons',
        autofocus: autofocus,
        label: label,
        onSelect: onSelect,
        onFocus: () {
          if (target != null) _set(() => target = null);
        },
        onArrow: (d) {
          final from = nav.current.value;
          return d == Direction.down && from != null && _openStrip(from);
        },
      );

  @override
  Widget build(BuildContext context) {
    final p = player.current;
    if (p == null) return const SizedBox.shrink();
    final promptOnly = prompt.value != null && !expanded;
    return Stack(children: [
      if (promptOnly) _prompt(p),
      if (!promptOnly && !_going) _panel(p),
      if (menu == 'audio')
        Panel<Track>(
          title: t('player.audio'),
          hint: trackHint(),
          options: [for (final a in p.audio) PanelOption(label: a.label, value: a, detail: a.detail.isEmpty ? null : a.detail)],
          selected: p.audio.where((a) => a.id == p.audioId).firstOrNull,
          onChoose: (track) {
            chooseAudio(track);
            _set(() => menu = null);
          },
          onClose: () => _set(() => menu = null),
        ),
      if (menu == 'subtitles') _subtitles(p),
      if (menu == 'quality')
        Menu<int>(
          title: t('player.quality'),
          options: [for (final q in qualities) MenuOption(label: q.label, value: q.kbps)],
          selected: p.quality,
          onChoose: chooseQuality,
          onClose: () => _set(() => menu = null),
        ),
    ]);
  }

  Widget _subtitles(Playback p) {
    final all = [subtitlesOff(), ...p.subtitles];
    return Panel<Track>(
      title: t('player.subtitles'),
      hint: trackHint(),
      options: [for (final s in all) PanelOption(label: s.label, value: s, detail: s.detail.isEmpty ? null : s.detail)],
      selected: all.where((s) => s.id == p.subtitleId).firstOrNull,
      onChoose: (track) {
        chooseSubtitle(track);
        _set(() => menu = null);
      },
      onClose: () => _set(() => menu = null),
    );
  }

  // The corner card of an unexpanded prompt.
  Widget _prompt(Playback p) {
    final which = prompt.value;
    final next = which == Prompt.next ? nextEntry() : null;
    final playing = appState.value.player.state == PlayerState.playing;
    final intro = which == Prompt.intro && introIn.value != null;
    return Positioned(
      right: D.edge,
      bottom: 110,
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
        if (next != null) ...[_nextCard(next), const SizedBox(height: 16)],
        Focusable(
          options: FocusOptions(
            scope: 'osd',
            autofocus: true,
            label: which == Prompt.intro ? t('player.skipIntro') : t('player.playNow'),
            onSelect: acceptPrompt,
            onArrow: (_) {
              _set(() => expanded = true);
              return true;
            },
          ),
          builder: (context, focused) => Lift(
            on: focused,
            child: Container(
              height: 64,
              padding: const EdgeInsets.symmetric(horizontal: 32),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(color: focused ? accent.value : const Color(0xff2a2f3a), borderRadius: BorderRadius.circular(8)),
              child: Stack(alignment: Alignment.center, children: [
                if (intro) Positioned.fill(left: -32, right: -32, child: _IntroFill(playing: playing)),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(which == Prompt.intro ? t('player.skipIntro') : t('player.playNow'),
                      style: inter(T.body, weight: FontWeight.w600, color: focused ? C.accentText : C.text)),
                  if (intro) ...[
                    const SizedBox(width: 12),
                    Opacity(
                      opacity: 0.7,
                      child: Text('${introIn.value}', style: inter(T.body, weight: FontWeight.w600, color: focused ? C.accentText : C.text, features: tabular)),
                    ),
                  ],
                ]),
              ]),
            ),
          ),
        ),
        if (which == Prompt.next && nextShare.value != null) ...[
          const SizedBox(height: 16),
          Container(
            width: 240,
            height: 6,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(color: _alpha(0.25), borderRadius: BorderRadius.circular(3)),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: nextShare.value!),
              duration: nextTimed.value ? const Duration(milliseconds: 100) : const Duration(seconds: 1),
              builder: (_, v, _) => FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: v.clamp(0, 1), child: const ColoredBox(color: _white)),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Text(t('player.dismiss'), style: inter(19, color: _alpha(0.7))),
      ]),
    );
  }

  Widget _nextCard(QueueEntry next) {
    final q = player.queue;
    final n = q != null ? position(q, next.entry) : null;
    final at = n != null ? t('player.upNextAt', {'n': n, 'total': q!.total}) : t('player.upNext');
    final path = still(next.item);
    const blank = SizedBox(width: 320, height: 180, child: ColoredBox(color: Color(0xff2a2f3a)));
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: const Color(0xcc000000), borderRadius: BorderRadius.circular(12)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 320,
            height: 180,
            child: path == null ? blank : NetImage(provider().image(path, 320, 180, blur: hidden(next.item)), fallback: blank),
          ),
        ),
        const SizedBox(width: 20),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(at, style: inter(19, color: _alpha(0.7))),
            Text(entryTitle(next.item), maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(T.body, weight: FontWeight.w700)),
            Text(entryLine(next.item), maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(T.fsMeta, color: _alpha(0.85))),
            if (nextIn.value != null)
              Padding(padding: const EdgeInsets.only(top: 6), child: Text(t('player.startsIn', {'n': nextIn.value!}), style: inter(19, color: _alpha(0.75)))),
          ]),
        ),
      ]),
    );
  }

  Widget _panel(Playback p) {
    final k = appState.value.player;
    final length = _length;
    final paused = k.state == PlayerState.paused;
    final scrubbing = target != null;
    final tall = strip != null;
    final pages = _pages;
    final playingAudio = p.audio.where((a) => a.id == p.audioId).firstOrNull?.audio;
    final now = DateTime.now();
    final ends = now.add(Duration(milliseconds: ((length - k.time) * 1000).round().clamp(0, 1 << 40)));
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: tall ? 820 : 460,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: const [Color(0x00000000), Color(0xe0000000), Color(0xe0000000)],
            stops: [0, tall ? 0.3 : 0.45, 1],
          ),
        ),
        child: Stack(children: [
          Padding(
            padding: EdgeInsets.fromLTRB(D.edge, tall ? 140 : 120, D.edge, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(
                  child: AnimatedOpacity(
                    opacity: scrubbing ? 0 : 1,
                    duration: fast,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(p.heading, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(44, weight: w750, height: 1.35)),
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(p.item.kind == Kind.episode ? entryLine(p.item) : p.subheading,
                            maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(T.fsMeta, color: _alpha(0.75), height: 1.35)),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Badges([...badges(p.item, playingAudio), if (p.transcoded) t('player.converted')]),
                      ),
                    ]),
                  ),
                ),
                const SizedBox(width: 48),
                AnimatedOpacity(
                  opacity: scrubbing ? 0 : 1,
                  duration: fast,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(hhmm(now), style: inter(40, weight: FontWeight.w700, features: tabular, height: 1.35)),
                    Text(t('player.endsAt', {'time': hhmm(ends)}), style: inter(T.fsMeta, color: _alpha(0.75), height: 1.35)),
                  ]),
                ),
              ]),
              const SizedBox(height: 26),
              Row(children: [
                Text(clock(target ?? k.time), style: inter(T.fsMeta, color: _alpha(0.8), features: tabular)),
                const SizedBox(width: 24),
                Expanded(child: _bar(p, length, k.time)),
                const SizedBox(width: 24),
                Text('-${clock(length - (target ?? k.time))}', style: inter(T.fsMeta, color: _alpha(0.8), features: tabular)),
              ]),
              const SizedBox(height: 28),
              Row(children: [
                _action(paused ? _play : _pause, paused ? t('player.play') : t('player.pause'), () => bridge.send('set-paused', {'paused': !paused}), autofocus: true),
                if (prompt.value == Prompt.intro) ...[const SizedBox(width: 14), _action(_skip, t('player.skipIntro'), acceptPrompt, named: true)],
                if (nextEntry() != null) ...[const SizedBox(width: 14), _action(_next, t('player.next'), playNextNow)],
                const Spacer(),
                if (p.audio.length > 1) ...[
                  _track(_audio, t('player.audio'), p.audio.where((a) => a.id == p.audioId).firstOrNull?.label ?? '—', () => _set(() => menu = 'audio')),
                  const SizedBox(width: 14),
                ],
                if (p.subtitles.isNotEmpty) ...[
                  _track(_subtitlesIcon, t('player.subtitles'), p.subtitles.where((s) => s.id == p.subtitleId).firstOrNull?.label ?? t('settings.off'),
                      () => _set(() => menu = 'subtitles')),
                  const SizedBox(width: 14),
                ],
                _track(_quality, t('player.quality'), qualityOf(p.quality).label, () => _set(() => menu = 'quality')),
              ]),
              if (strip != null)
                Strip(key: ValueKey(strip), page: strip!, pages: pages, onPage: (page) => _set(() => strip = page), onClose: _closeStrip),
            ]),
          ),
          // Down opens the strip; the chevron hints at it. On the strip it
          // shows while another page follows.
          if (strip == null ? pages.isNotEmpty : pages.indexOf(strip!) < pages.length - 1)
            Positioned(left: 0, right: 0, bottom: 6, child: Center(child: OsdIcon(chevron, size: 36, color: _alpha(0.45)))),
        ]),
      ),
    );
  }

  Widget _bar(Playback p, double length, double time) => Focusable(
        options: FocusOptions(scope: 'osd', label: 'scrubber', onArrow: _scrub, onSelect: _commitScrub),
        builder: (context, focused) => LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth;
          double x(double seconds) => length > 0 ? (seconds / length * w).clamp(0, w) : 0;
          final h = focused ? 12.0 : 8.0;
          final at = target;
          return SizedBox(
            height: 12,
            child: Stack(clipBehavior: Clip.none, alignment: Alignment.centerLeft, children: [
              if (focused)
                Positioned(
                  left: -7,
                  right: -7,
                  top: -7,
                  bottom: -7,
                  child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(13), border: Border.all(color: C.text, width: 3))),
                ),
              Positioned(
                left: 0,
                right: 0,
                top: (12 - h) / 2,
                height: h,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(h / 2),
                  child: Stack(children: [
                    Positioned.fill(child: ColoredBox(color: _alpha(0.25))),
                    // The intro and every credits marker, as lighter stretches.
                    for (final m in [if (p.intro != null) p.intro!, ...p.allCredits])
                      Positioned(left: x(m.start / 1000), width: x(m.end / 1000) - x(m.start / 1000), top: 0, bottom: 0, child: ColoredBox(color: _alpha(0.45))),
                    Positioned(left: 0, top: 0, bottom: 0, width: x(time), child: const ColoredBox(color: C.text)),
                  ]),
                ),
              ),
              if (at != null)
                Positioned(
                  left: x(at),
                  bottom: 22 - (12 - h) / 2,
                  child: FractionalTranslation(
                    translation: const Offset(-0.5, 0),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      if (thumb != null) ...[_Preview(thumb!), const SizedBox(height: 6)],
                      Text(clock(at), style: inter(T.fsMeta, weight: w650)),
                      const SizedBox(height: 6),
                      const SizedBox(width: 4, height: 24, child: ColoredBox(color: C.text)),
                    ]),
                  ),
                ),
            ]),
          );
        }),
      );

  // Playback actions show their label on focus; a temporary one keeps it.
  Widget _action(String icon, String name, void Function() onSelect, {bool autofocus = false, bool named = false}) => Focusable(
        options: _control(name, onSelect, autofocus: autofocus),
        builder: (context, focused) {
          final fg = focused ? C.accentText : C.text;
          final label = focused || named;
          return Lift(
            on: focused,
            child: Container(
              height: 68,
              constraints: const BoxConstraints(minWidth: 68),
              padding: label ? const EdgeInsets.fromLTRB(24, 0, 30, 0) : const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                color: focused ? accent.value : const Color(0x73000000),
                borderRadius: BorderRadius.circular(34),
                border: Border.all(color: focused ? const Color(0x00000000) : _alpha(0.18), width: 1.5),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
                OsdIcon(icon, fill: true, size: 26, color: fg),
                if (label) ...[
                  const SizedBox(width: 12),
                  TweenAnimationBuilder<double>(
                    key: ValueKey('$name/$focused'),
                    tween: Tween(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 200),
                    curve: ease,
                    builder: (_, v, child) => Opacity(opacity: v, child: child),
                    child: Text(name, style: inter(T.fsMeta, weight: w650, color: fg)),
                  ),
                ],
              ]),
            ),
          );
        },
      );

  // A track setting with its current choice; Select opens the choices.
  Widget _track(String icon, String what, String which, void Function() onSelect) => Focusable(
        options: _control(what, onSelect),
        builder: (context, focused) {
          final fg = focused ? C.accentText : C.text;
          return Lift(
            on: focused,
            child: Container(
              height: 68,
              padding: const EdgeInsets.fromLTRB(20, 0, 18, 0),
              decoration: BoxDecoration(
                color: focused ? accent.value : const Color(0x73000000),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: focused ? const Color(0x00000000) : _alpha(0.18), width: 1.5),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                OsdIcon(icon, size: 26, color: fg),
                const SizedBox(width: 14),
                Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(what.toUpperCase(),
                      style: inter(14, weight: FontWeight.w700, letterSpacing: 1.4, height: 1.2, color: focused ? const Color(0x99000000) : _alpha(0.6))),
                  Text(which, style: inter(T.fsMeta, weight: FontWeight.w600, height: 1.2, color: fg)),
                ]),
                const SizedBox(width: 14 + 4),
                Opacity(opacity: 0.5, child: OsdIcon(chevrons, size: 20, color: fg)),
              ]),
            ),
          );
        },
      );
}

/// The intro button's fill over the countdown, paused with playback.
class _IntroFill extends StatefulWidget {
  const _IntroFill({required this.playing});
  final bool playing;

  @override
  State<_IntroFill> createState() => _IntroFillState();
}

class _IntroFillState extends State<_IntroFill> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(seconds: introAfter));

  @override
  void initState() {
    super.initState();
    if (widget.playing) _c.forward();
  }

  @override
  void didUpdateWidget(_IntroFill old) {
    super.didUpdateWidget(old);
    if (widget.playing) {
      _c.forward();
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, _) => FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: _c.value, child: ColoredBox(color: _alpha(0.3))),
      );
}

/// A scrub preview: an image, or one tile of a sheet seen through a window
/// the size of one tile.
class _Preview extends StatelessWidget {
  const _Preview(this.frame);
  final Frame frame;

  ImageProvider? get _image {
    if (frame.url != null) return netImage(frame.url!);
    final b = frame.bytes;
    if (b == null) return null;
    return MemoryImage(b);
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final tile = frame.tile;
    const w = 320.0;
    final h = tile != null ? w * tile.height / tile.width : 180.0;
    return Container(
      width: w + 6,
      height: h + 6,
      decoration: BoxDecoration(color: const Color(0xff000000), borderRadius: BorderRadius.circular(6), border: Border.all(color: C.text, width: 3)),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: image == null
            ? null
            : tile == null
                ? Image(image: image, fit: BoxFit.cover, gaplessPlayback: true)
                : Stack(clipBehavior: Clip.hardEdge, children: [
                    Positioned(
                      left: -tile.column * w,
                      top: -tile.row * h,
                      width: tile.columns * w,
                      child: Image(image: image, fit: BoxFit.fitWidth, gaplessPlayback: true),
                    ),
                  ]),
      ),
    );
  }
}

// The icons on the player controls.
const _play = 'M7 4.5v15a1 1 0 0 0 1.5.86l12.5-7.5a1 1 0 0 0 0-1.72L8.5 3.64A1 1 0 0 0 7 4.5z';
const _pause =
    'M7 4h2.5a1.2 1.2 0 0 1 1.2 1.2v13.6a1.2 1.2 0 0 1-1.2 1.2H7a1.2 1.2 0 0 1-1.2-1.2V5.2A1.2 1.2 0 0 1 7 4zm7.5 0H17a1.2 1.2 0 0 1 1.2 1.2v13.6A1.2 1.2 0 0 1 17 20h-2.5a1.2 1.2 0 0 1-1.2-1.2V5.2A1.2 1.2 0 0 1 14.5 4z';
const _next = 'M5 5.5v13a1 1 0 0 0 1.53.85L16 13.2V18a1 1 0 0 0 2 0V6a1 1 0 0 0-2 0v4.8L6.53 4.65A1 1 0 0 0 5 5.5z';
const _skip = 'M3 6.2v11.6a.8.8 0 0 0 1.25.66L12 13.1v4.7a.8.8 0 0 0 1.25.66l8.2-5.8a.8.8 0 0 0 0-1.32l-8.2-5.8A.8.8 0 0 0 12 6.2v4.7L4.25 5.54A.8.8 0 0 0 3 6.2z';
const _audio = 'M2.5 10v4M6.5 6.5v11M10.5 3.5v17M14.5 8v8M18.5 5.5v13M22 10v4';
const _subtitlesIcon = 'M4.5 5h15a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2h-15a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2zM7 15h4M14 15h3M7 11h2M12 11h5';
const _quality = 'M12 14.5l4-4.5M3.4 19a10 10 0 1 1 17.2 0';
const chevron = 'M6 9.5l6 5 6-5';
const chevrons = 'm7 9 5-5 5 5M7 15l5 5 5-5';

/// A 24-unit player icon, filled for playback actions or stroked for settings.
class OsdIcon extends StatelessWidget {
  const OsdIcon(this.d, {super.key, this.fill = false, required this.size, required this.color});
  final String d;
  final bool fill;
  final double size;
  final Color color;

  static final _paths = <String, Path>{};

  @override
  Widget build(BuildContext context) =>
      SizedBox.square(dimension: size, child: CustomPaint(painter: _OsdIconPainter(_paths.putIfAbsent(d, () => parsePath(d)), fill, color)));
}

class _OsdIconPainter extends CustomPainter {
  _OsdIconPainter(this.path, this.fill, this.color);
  final Path path;
  final bool fill;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final paint = Paint()..color = color;
    if (!fill) {
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_OsdIconPainter old) => old.path != path || old.fill != fill || old.color != color;
}
