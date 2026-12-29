// The player controls over Kodi's video.
// Over video only black, white and opaque colours blend correctly. Keys open
// the full controls. Playback prompts open a corner card, which an arrow key
// expands to the full controls. Down from the controls opens a strip with
// the playing item's chapters and its play queue.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../data.dart';
import '../format.dart';
import '../i18n.dart';
import '../keys.dart';
import '../nav.dart';
import '../player/playback.dart';
import '../player/queue.dart';
import '../player/scrub.dart';
import '../player/tracks.dart';
import '../session.dart';
import '../spoilers.dart';
import '../theme.dart';
import '../widgets/controls.dart';
import '../widgets/icon.dart';
import '../widgets/image.dart';
import '../widgets/info.dart';
import '../widgets/item_actions.dart';
import '../widgets/panel.dart';
import '../widgets/text.dart';
import '../widgets/tile.dart';
import 'osd_strip.dart';

enum _OsdMenu { audio, subtitles, quality }

/// Idle time before the controls hide; not while paused, scrubbing, in a
/// menu or showing a prompt.
const _hideAfter = Duration(seconds: 5);

bool _sameFrame(Frame? a, Frame? b) => switch ((a, b)) {
      (null, null) => true,
      (BytesFrame a, BytesFrame b) => identical(a.bytes, b.bytes),
      (TileFrame a, TileFrame b) => a.url == b.url && a.tile == b.tile,
      _ => false,
    };

/// Hide the controls and dismiss any prompt, including Up next autoplay.
void osdBack() {
  if (player.prompt.value != null) player.dismissPrompt();
  bridge.send('osd-off', {'back': true});
}

const _white = Color(0xffffffff);
Color _alpha(double a) => _white.withValues(alpha: a);

class Osd extends StatefulWidget {
  const Osd({super.key});

  @override
  State<Osd> createState() => _OsdState();
}

class _OsdState extends State<Osd> {
  late final Listenable _watched = Listenable.merge([appSteady, player, player.prompt]);
  bool expanded = false;
  double? target;
  Frame? thumb;
  _OsdMenu? menu;
  StripPage? strip;
  // The control Down opened the strip from, where focus returns.
  FocusEntry? _stripFrom;
  final _scrubber = Scrubber();
  final _clock = Stopwatch()..start();
  Timer? _hideTimer;
  Object? _idleKey;
  bool _wasOsd = false;
  // The page stays blank after a prompt closes until Kodi hides it, so the
  // full controls don't flash.
  Prompt? _lastPrompt;
  bool _going = false;
  String? _playbackId;

  @override
  void initState() {
    super.initState();
    _watched.addListener(_changed);
    _changed(notify: false);
  }

  @override
  void dispose() {
    _watched.removeListener(_changed);
    _hideTimer?.cancel();
    super.dispose();
  }

  // Any key restarts the hide timer while the OSD is up.
  bool _onKey(RemoteKey _) {
    if (appState.value.mode == Mode.osd) _arm(force: true);
    return false;
  }

  void _changed({bool notify = true}) {
    final s = appState.value;
    final osd = s.mode == Mode.osd;
    // Leaving the controls resets what they had open.
    if (!osd && _wasOsd) {
      expanded = false;
      target = null;
      thumb = null;
      menu = null;
      strip = null;
      _scrubber.reset();
    }
    final id = player.current?.id;
    if (id != _playbackId) {
      _playbackId = id;
      target = null;
      thumb = null;
      _scrubber.reset();
    }
    final shown = osd || _wasOsd;
    _wasOsd = osd;
    _follow();
    // Hidden controls build nothing; they build again as they show.
    if (notify && mounted && shown) setState(() {});
  }

  void _follow() {
    final now = player.prompt.value;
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
    final idle = s.mode == Mode.osd && s.player.state == PlayerState.playing && menu == null && strip == null && target == null && player.prompt.value == null;
    final key = (s.mode, s.player.state, menu, strip, target, player.prompt.value);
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
    final now = bridge.keyTime ?? _clock.elapsedMicroseconds / 1e6;
    final at = _scrubber.step(
      d: d,
      now: now,
      from: target ?? appState.value.player.time,
      duration: _length,
    );
    _set(() => target = at);
    // Previews would show unwatched scenes.
    if (hidden(player.current?.item)) {
      if (thumb != null) setState(() => thumb = null);
      return true;
    }
    final playbackId = player.current?.id;
    player.thumbs().then((b) {
      if (!mounted || target != at || player.current?.id != playbackId) return;
      final next = b?.frameAt(at);
      if (!_sameFrame(thumb, next)) setState(() => thumb = next);
    });
    return true;
  }

  void _cancelScrub() {
    _scrubber.reset();
    if (target == null && thumb == null) return;
    _set(() {
      target = null;
      thumb = null;
    });
  }

  void _commitScrub() {
    _scrubber.reset();
    final at = target;
    if (at == null) return;
    player.seekTo(at);
    _set(() {
      target = null;
      thumb = null;
    });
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
        group: 'osd-buttons',
        autofocus: autofocus,
        label: label,
        onSelect: onSelect,
        onFocus: _cancelScrub,
        onArrow: (d) {
          final from = nav.current.value;
          return d == Direction.down && from != null && _openStrip(from);
        },
      );

  @override
  Widget build(BuildContext context) {
    final p = player.current;
    if (p == null) return const SizedBox.shrink();
    final promptOnly = player.prompt.value != null && !expanded;
    return KeyHandler(
      anyScope: true,
      onKey: _onKey,
      child: Stack(children: [
        if (promptOnly) _prompt(p),
        if (!promptOnly && !_going) _panel(p),
        if (!promptOnly && !_going && target != null) BackHandler(onBack: _cancelScrub),
        if (menu == _OsdMenu.audio)
          Panel<Track>(
            title: t('player.audio'),
            hint: trackHint(),
            options: [for (final a in p.audio) PanelOption(label: a.label, value: a, detail: a.detail.isEmpty ? null : a.detail)],
            selected: p.audio.where((a) => a.id == p.audioId).firstOrNull,
            onChoose: (track) {
              player.chooseAudio(track);
              _set(() => menu = null);
            },
            onClose: () => _set(() => menu = null),
          ),
        if (menu == _OsdMenu.subtitles) _subtitles(p),
        if (menu == _OsdMenu.quality)
          Panel<int>(
            title: t('player.quality'),
            options: [for (final q in qualities) PanelOption(label: q.label, value: q.kbps)],
            selected: p.quality,
            onChoose: (kbps) {
              player.chooseQuality(kbps);
              _set(() => menu = null);
            },
            onClose: () => _set(() => menu = null),
          ),
      ]),
    );
  }

  Widget _subtitles(Playback p) {
    final all = [subtitlesOff(), ...p.subtitles];
    return Panel<Track>(
      title: t('player.subtitles'),
      hint: trackHint(),
      options: [for (final s in all) PanelOption(label: s.label, value: s, detail: s.detail.isEmpty ? null : s.detail)],
      selected: all.where((s) => s.id == p.subtitleId).firstOrNull,
      onChoose: (track) {
        player.chooseSubtitle(track);
        _set(() => menu = null);
      },
      onClose: () => _set(() => menu = null),
    );
  }

  // The corner card of an unexpanded prompt.
  Widget _prompt(Playback p) {
    final which = player.prompt.value;
    final next = which == Prompt.next ? player.nextEntry : null;
    final playing = appSteady.value.player.state == PlayerState.playing;
    return Positioned(
      right: D.edge,
      bottom: 110,
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
        if (next != null) ...[_nextCard(next), const SizedBox(height: 16)],
        Focusable(
          options: FocusOptions(
            autofocus: true,
            label: which == Prompt.intro ? t('player.skipIntro') : t('player.playNow'),
            onSelect: player.acceptPrompt,
            onArrow: (_) {
              _set(() => expanded = true);
              return true;
            },
          ),
          builder: (context, focused) => Lift(
            on: focused,
            child: Container(
              height: 64,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(color: focused ? AppTheme.of(context).accent : const Color(0xff2a2f3a), borderRadius: BorderRadius.circular(8)),
              child: Stack(alignment: Alignment.center, children: [
                if (which == Prompt.intro)
                  Positioned.fill(
                    child: ValueListenableBuilder<int?>(
                      valueListenable: player.introIn,
                      builder: (_, left, _) => left == null
                          ? const SizedBox.shrink()
                          : _CountdownFill(
                              duration: const Duration(seconds: introAfter),
                              initial: ((introAfter - left) / introAfter).clamp(0.0, 1.0),
                              playing: playing,
                              color: _alpha(0.3),
                            ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    OrielText(which == Prompt.intro ? t('player.skipIntro') : t('player.playNow'),
                        style: inter(T.body, weight: FontWeight.w600, color: focused ? C.accentText : C.text)),
                    if (which == Prompt.intro)
                      ValueListenableBuilder<int?>(
                        valueListenable: player.introIn,
                        builder: (_, left, _) => left == null
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(left: 12),
                                child: OrielText(
                                  '$left',
                                  style: inter(T.body, weight: FontWeight.w600, color: (focused ? C.accentText : C.text).withValues(alpha: 0.7), features: tabular),
                                ),
                              ),
                      ),
                  ]),
                ),
              ]),
            ),
          ),
        ),
        if (which == Prompt.next)
          ValueListenableBuilder<bool>(
            valueListenable: player.nextTimed,
            builder: (_, timed, _) {
              if (timed) {
                return Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Container(
                    width: 240,
                    height: 6,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(color: _alpha(0.25), borderRadius: BorderRadius.circular(3)),
                    child: _CountdownFill(
                      duration: const Duration(seconds: nextAfter),
                      initial: ((player.nextIn.value ?? nextAfter) / nextAfter).clamp(0.0, 1.0),
                      playing: playing,
                      reverse: true,
                      color: _white,
                    ),
                  ),
                );
              }
              return ValueListenableBuilder<double?>(
                valueListenable: player.nextShare,
                builder: (_, share, _) => share == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Container(
                          width: 240,
                          height: 6,
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(color: _alpha(0.25), borderRadius: BorderRadius.circular(3)),
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(end: share),
                            duration: const Duration(seconds: 1),
                            builder: (_, v, _) => FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: v.clamp(0, 1), child: const ColoredBox(color: _white)),
                          ),
                        ),
                      ),
              );
            },
          ),
        const SizedBox(height: 16),
        OrielText(t('player.dismiss'), style: inter(19, color: _alpha(0.7))),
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
            child: path == null ? blank : NetImage(session.provider.image(path, 320, 180, blur: hidden(next.item)), fallback: blank),
          ),
        ),
        const SizedBox(width: 20),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            OrielText(at, style: inter(19, color: _alpha(0.7))),
            OrielText(entryTitle(next.item), maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(T.body, weight: FontWeight.w700)),
            OrielText(entryLine(next.item), maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(T.fsMeta, color: _alpha(0.85))),
            ValueListenableBuilder<int?>(
              valueListenable: player.nextIn,
              builder: (_, left, _) => left == null
                  ? const SizedBox.shrink()
                  : Padding(padding: const EdgeInsets.only(top: 6), child: OrielText(t('player.startsIn', {'n': left}), style: inter(19, color: _alpha(0.75)))),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _panel(Playback p) {
    final k = appSteady.value.player;
    final length = _length;
    final paused = k.state == PlayerState.paused;
    final scrubbing = target != null;
    final tall = strip != null;
    final pages = _pages;
    final playingAudio = p.audio.where((a) => a.id == p.audioId).firstOrNull?.audio;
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
                    duration: AppTheme.of(context).reduceMotion ? Duration.zero : fast,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      OrielText(p.heading, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(44, weight: w750, height: 1.35)),
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: OrielText(p.item.kind == Kind.episode ? entryLine(p.item) : p.subheading,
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
                  duration: AppTheme.of(context).reduceMotion ? Duration.zero : fast,
                  child: ValueListenableBuilder<AppState>(
                    valueListenable: appState,
                    builder: (_, s, _) {
                      final now = DateTime.now();
                      final ends = now.add(Duration(milliseconds: ((length - s.player.time) * 1000).round().clamp(0, 1 << 40)));
                      return Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        OrielText(hhmm(now), style: inter(40, weight: FontWeight.w700, features: tabular, height: 1.35)),
                        OrielText(t('player.endsAt', {'time': hhmm(ends)}), style: inter(T.fsMeta, color: _alpha(0.75), height: 1.35)),
                      ]);
                    },
                  ),
                ),
              ]),
              const SizedBox(height: 26),
              Row(children: [
                ValueListenableBuilder<AppState>(
                  valueListenable: appState,
                  builder: (_, s, _) => OrielText(clock(target ?? s.player.time), style: inter(T.fsMeta, color: _alpha(0.8), features: tabular)),
                ),
                const SizedBox(width: 24),
                Expanded(child: _bar(p, length)),
                const SizedBox(width: 24),
                ValueListenableBuilder<AppState>(
                  valueListenable: appState,
                  builder: (_, s, _) => OrielText('-${clock(length - (target ?? s.player.time))}', style: inter(T.fsMeta, color: _alpha(0.8), features: tabular)),
                ),
              ]),
              const SizedBox(height: 28),
              Row(children: [
                _action(paused ? 'osdPlay' : 'osdPause', paused ? t('player.play') : t('player.pause'), () => bridge.send('set-paused', {'paused': !paused}), autofocus: true),
                if (player.prompt.value == Prompt.intro) ...[const SizedBox(width: 14), _action('osdSkip', t('player.skipIntro'), player.acceptPrompt, named: true)],
                if (player.nextEntry != null) ...[const SizedBox(width: 14), _action('osdNext', t('player.next'), player.playNextNow)],
                const Spacer(),
                if (p.audio.length > 1) ...[
                  _track('osdAudio', t('player.audio'), p.audio.where((a) => a.id == p.audioId).firstOrNull?.label ?? '—', () => _set(() => menu = _OsdMenu.audio)),
                  const SizedBox(width: 14),
                ],
                if (p.subtitles.isNotEmpty) ...[
                  _track('osdSubtitles', t('player.subtitles'), p.subtitles.where((s) => s.id == p.subtitleId).firstOrNull?.label ?? t('settings.off'),
                      () => _set(() => menu = _OsdMenu.subtitles)),
                  const SizedBox(width: 14),
                ],
                _track('osdQuality', t('player.quality'), qualityOf(p.quality).label, () => _set(() => menu = _OsdMenu.quality)),
              ]),
              if (strip != null)
                Strip(key: ValueKey(strip), page: strip!, pages: pages, onPage: (page) => _set(() => strip = page), onClose: _closeStrip),
            ]),
          ),
          // Down opens the strip; the chevron hints at it. On the strip it
          // shows while another page follows.
          if (strip == null ? pages.isNotEmpty : pages.indexOf(strip!) < pages.length - 1)
            Positioned(left: 0, right: 0, bottom: 6, child: Center(child: OrielIcon('chevron', size: 36, strokeWidth: 2.2, color: _alpha(0.45)))),
        ]),
      ),
    );
  }

  Widget _bar(Playback p, double length) => Focusable(
        options: FocusOptions(label: 'scrubber', onArrow: _scrub, onSelect: _commitScrub),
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
                      if (m.end > m.start)
                        Positioned(
                          left: x(m.start / 1000),
                          width: (x(m.end / 1000) - x(m.start / 1000)).clamp(0, w),
                          top: 0,
                          bottom: 0,
                          child: ColoredBox(color: _alpha(0.45)),
                        ),
                    Positioned.fill(
                      child: ValueListenableBuilder<AppState>(
                        valueListenable: appState,
                        builder: (_, s, _) => FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: length > 0 ? (s.player.time / length).clamp(0.0, 1.0) : 0.0,
                          child: const ColoredBox(color: C.text),
                        ),
                      ),
                    ),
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
                      OrielText(clock(at), style: inter(T.fsMeta, weight: w650)),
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
                color: focused ? AppTheme.of(context).accent : const Color(0x73000000),
                borderRadius: BorderRadius.circular(34),
                border: Border.all(color: focused ? const Color(0x00000000) : _alpha(0.18), width: 1.5),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
                OrielIcon(icon, size: 26, color: fg),
                if (label) ...[
                  const SizedBox(width: 12),
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: AppTheme.of(context).reduceMotion ? Duration.zero : const Duration(milliseconds: 200),
                    curve: ease,
                    builder: (_, v, _) => OrielText(name, style: inter(T.fsMeta, weight: w650, color: fg.withValues(alpha: v))),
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
                color: focused ? AppTheme.of(context).accent : const Color(0x73000000),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: focused ? const Color(0x00000000) : _alpha(0.18), width: 1.5),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                OrielIcon(icon, size: 26, strokeWidth: 2.2, color: fg),
                const SizedBox(width: 14),
                Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  OrielText(what, style: inter(T.label, weight: FontWeight.w600, height: 1.2, color: focused ? const Color(0x99000000) : _alpha(0.7))),
                  OrielText(which, style: inter(T.fsMeta, weight: FontWeight.w600, height: 1.2, color: fg)),
                ]),
                const SizedBox(width: 14 + 4),
                OrielIcon('chevrons', size: 20, strokeWidth: 2.2, color: fg.withValues(alpha: 0.5)),
              ]),
            ),
          );
        },
      );
}

/// A countdown fill bar driven by an [AnimationController], paused with playback.
class _CountdownFill extends StatefulWidget {
  const _CountdownFill({required this.duration, required this.playing, required this.color, this.reverse = false, this.initial});
  final Duration duration;
  final bool playing;
  final Color color;
  final bool reverse;
  final double? initial;

  @override
  State<_CountdownFill> createState() => _CountdownFillState();
}

class _CountdownFillState extends State<_CountdownFill> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: (widget.initial ?? (widget.reverse ? 1.0 : 0.0)).clamp(0.0, 1.0),
  );

  void _drive() {
    if (!widget.playing) {
      _c.stop();
    } else if (widget.reverse) {
      _c.reverse();
    } else {
      _c.forward();
    }
  }

  @override
  void initState() {
    super.initState();
    _drive();
  }

  @override
  void didUpdateWidget(_CountdownFill old) {
    super.didUpdateWidget(old);
    if (old.duration != widget.duration) _c.duration = widget.duration;
    if (old.playing != widget.playing || old.reverse != widget.reverse || old.duration != widget.duration) _drive();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, _) => FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: _c.value, child: ColoredBox(color: widget.color)),
      );
}

/// A scrub preview: an image, or one tile of a sheet seen through a window
/// the size of one tile.
class _Preview extends StatefulWidget {
  const _Preview(this.frame);
  final Frame frame;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  late ImageProvider _image;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageInfo? _info;

  ImageProvider _resolveProvider(Frame frame) => switch (frame) {
        BytesFrame(:final bytes) => MemoryImage(bytes),
        TileFrame(:final url, :final headers) => netImage(url, headers: headers),
      };

  void _unsubscribe() {
    if (_stream != null && _listener != null) _stream!.removeListener(_listener!);
    _stream = null;
    _listener = null;
  }

  void _bindSheet() {
    _unsubscribe();
    if (widget.frame is! TileFrame) {
      _info?.dispose();
      _info = null;
      return;
    }
    final stream = _image.resolve(ImageConfiguration.empty);
    _stream = stream;
    final listener = ImageStreamListener(
      (info, sync) {
        final prev = _info;
        _info = info;
        prev?.dispose();
        if (!sync && mounted) setState(() {});
      },
      onError: (_, _) {},
    );
    _listener = listener;
    stream.addListener(listener);
  }

  @override
  void initState() {
    super.initState();
    _image = _resolveProvider(widget.frame);
    _bindSheet();
  }

  @override
  void didUpdateWidget(_Preview old) {
    super.didUpdateWidget(old);
    final sameSource = switch ((old.frame, widget.frame)) {
      (BytesFrame a, BytesFrame b) => identical(a.bytes, b.bytes),
      (TileFrame a, TileFrame b) => a.url == b.url,
      _ => false,
    };
    if (!sameSource) {
      _image = _resolveProvider(widget.frame);
      _bindSheet();
    }
  }

  @override
  void dispose() {
    _unsubscribe();
    _info?.dispose();
    _info = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frame = widget.frame;
    const w = 320.0;
    final h = switch (frame) {
      BytesFrame() => 180.0,
      TileFrame(:final tile) => w * tile.height / tile.width,
    };
    final sheet = _info?.image;
    return Container(
      width: w + 6,
      height: h + 6,
      decoration: BoxDecoration(color: const Color(0xff000000), borderRadius: BorderRadius.circular(6), border: Border.all(color: C.text, width: 3)),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: switch (frame) {
          BytesFrame() => Image(image: _image, fit: BoxFit.cover, gaplessPlayback: true),
          TileFrame(:final tile) => sheet == null ? null : CustomPaint(painter: _TileSheetPainter(sheet, tile), size: Size(w, h)),
        },
      ),
    );
  }
}

class _TileSheetPainter extends CustomPainter {
  _TileSheetPainter(this.image, this.tile);
  final ui.Image image;
  final TileRect tile;

  @override
  void paint(Canvas canvas, Size size) {
    if (image.width <= 0 || image.height <= 0 || tile.columns <= 0 || tile.width <= 0 || tile.height <= 0) return;
    final tw = image.width / tile.columns;
    final th = tw * tile.height / tile.width;
    final src = Rect.fromLTWH(tile.column * tw, tile.row * th, tw, th);
    canvas.drawImageRect(image, src, Offset.zero & size, Paint()..filterQuality = FilterQuality.medium);
  }

  @override
  bool shouldRepaint(_TileSheetPainter old) => old.image != image || old.tile != tile;
}
