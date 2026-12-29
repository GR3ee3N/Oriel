// Post-Play screen: shrinks final credits into the PiP videowindow in the
// top-left corner while showing Up Next and related titles, then seamlessly
// switches the PiP slot to Replay once playback ends (or opens full-screen
// directly after EOF / skipped final credits).

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../actions.dart';
import '../data.dart';
import '../format.dart';
import '../i18n.dart';
import '../keys.dart';
import '../nav.dart';
import '../player/playback.dart';
import '../player/queue.dart';
import '../router.dart';
import '../session.dart';
import '../spoilers.dart';
import '../theme.dart';
import '../widgets/backdrop.dart';
import '../widgets/controls.dart';
import '../widgets/icon.dart';
import '../widgets/image.dart' show preload;
import '../widgets/load.dart';
import '../widgets/row.dart';
import '../widgets/shelf.dart';
import '../widgets/status.dart';
import '../widgets/text.dart';
import '../widgets/tile.dart';
import 'osd_strip.dart';

/// PiP cutout geometry derived from [postPlayVideoRect] (sent to the display add-on).
final pipLeft = postPlayVideoRect.x.toDouble();
final pipTop = postPlayVideoRect.y.toDouble();
final pipWidth = postPlayVideoRect.width.toDouble();
final pipHeight = postPlayVideoRect.height.toDouble();

class PostPlay extends StatefulWidget {
  const PostPlay({super.key});

  @override
  State<PostPlay> createState() => _PostPlayState();
}

class _PostPlayState extends State<PostPlay> {
  late final Listenable _watched = Listenable.merge([player.postPlay, appSteady]);
  Load<List<MediaRow>>? _related;
  String? _relatedId;
  String? _preloadedStill;

  @override
  void initState() {
    super.initState();
    _watched.addListener(_changed);
    _syncRelated();
  }

  @override
  void dispose() {
    _watched.removeListener(_changed);
    _related?.removeListener(_changed);
    _related?.dispose();
    super.dispose();
  }

  void _changed() {
    _syncRelated();
    if (mounted) setState(() {});
  }

  void _syncRelated() {
    final state = player.postPlay.value;
    if (state == null) return;
    final source = state.source ?? (session.hasProvider ? session.provider : null);
    // Pre-warm the Replay still while final credits are still playing so the
    // EOF handoff shows the still on its very first frame.
    if (source != null && _preloadedStill != state.finished.id) {
      _preloadedStill = state.finished.id;
      final path = still(state.finished);
      final img = path != null ? source.image(path, postPlayVideoRect.width, postPlayVideoRect.height) : null;
      if (img != null) preload(img);
    }
    final id = state.finished.show?.id ?? state.finished.id;
    if (id == _relatedId && _related != null) return;
    _relatedId = id;
    _related?.removeListener(_changed);
    _related?.dispose();
    if (source == null) {
      _related = null;
      return;
    }
    _related = Load<List<MediaRow>>(() => source.related(id).catchError((Object _) => <MediaRow>[]), reload: false)..addListener(_changed);
  }

  bool _onKey(RemoteKey key) {
    final state = player.postPlay.value;
    if (state == null) return false;
    // Navigation also cancels autoplay if the next queue entry is still loading.
    if (key == RemoteKey.left || key == RemoteKey.right || key == RemoteKey.up || key == RemoteKey.down) {
      player.cancelPostPlayCountdown();
      return false;
    }
    if (state.live && key == RemoteKey.playpause) {
      final paused = appState.value.player.state == PlayerState.paused;
      bridge.send('set-paused', {'paused': !paused});
      return true;
    }
    if (state.live && key == RemoteKey.stop) {
      player.closePostPlay();
      return true;
    }
    return false;
  }

  void _openRelated(Item item) {
    player.closePostPlay();
    open(item);
  }

  void _goToShow(String showId) {
    player.closePostPlay();
    push(ShowRoute(showId));
  }

  @override
  Widget build(BuildContext context) {
    final state = player.postPlay.value;
    if (state == null) {
      // Keep the screen opaque while Mode.postplay is still tearing down to video.
      return const SizedBox.shrink();
    }
    final rows = (_related?.value ?? const <MediaRow>[]).where((h) => h.items.isNotEmpty).take(2).toList();
    final playing = state.live ? appSteady.value.player.state == PlayerState.playing : true;
    final backdropItem = state.next?.item ?? state.finished;
    return KeyHandler(
      onKey: _onKey,
      child: Stack(children: [
        // Single keyed background layer: opaque outside the rounded PiP cutout
        // while live (HDR-safe), unclipped after EOF — never shifts sibling indices.
        Positioned.fill(
          key: const ValueKey('postplay-bg'),
          child: ClipPath(
            clipper: state.live ? const _PipCutoutClipper() : null,
            child: Stack(fit: StackFit.expand, children: [
              const ColoredBox(color: C.bg),
              Backdrop(
                art: backdropItem.art.backdrop ?? backdropItem.art.showBackdrop ?? state.finished.art.backdrop ?? state.finished.art.showBackdrop,
                colors: backdropItem.art.colors ?? state.finished.art.colors,
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x990b0d12), Color(0xc80b0d12), C.bg],
                    stops: [0.0, 0.5, 0.92],
                  ),
                ),
              ),
            ]),
          ),
        ),
        Positioned(
          key: const ValueKey('postplay-video'),
          left: pipLeft,
          top: pipTop,
          width: pipWidth,
          height: pipHeight,
          child: _videoSlot(state),
        ),
        Positioned(
          key: const ValueKey('postplay-details'),
          left: pipLeft + pipWidth + 64,
          top: pipTop,
          right: D.edge,
          height: pipHeight,
          child: _details(state, playing),
        ),
        if (rows.isNotEmpty)
          Positioned(
            key: const ValueKey('postplay-shelf'),
            left: D.safeX,
            right: 0,
            top: pipTop + pipHeight + 36,
            bottom: 0,
            child: Shelf(
              inset: 24,
              lead: 0,
              children: [
                for (final hub in rows)
                  TileRow(
                    key: ValueKey(hub.id),
                    title: hubTitle(hub),
                    items: hub.items,
                    group: 'postplay-related-${hub.id}',
                    onSelect: _openRelated,
                  ),
              ],
            ),
          ),
        const Positioned(key: ValueKey('postplay-clock'), right: D.safeX, top: 36, child: Clock()),
      ]),
    );
  }

  Widget _videoSlot(PostPlayState state) {
    final path = still(state.finished);
    final source = state.source ?? (session.hasProvider ? session.provider : null);
    return Focusable(
      options: FocusOptions(
        group: 'postplay-top',
        label: state.live ? t('player.watchCredits') : t('player.replay'),
        onSelect: state.live ? player.exitPostPlayToVideo : player.replayPostPlay,
      ),
      builder: (context, focused) {
        final accent = AppTheme.of(context).accent;
        return Stack(clipBehavior: Clip.none, children: [
          if (!state.live)
            Positioned.fill(
              child: Stack(fit: StackFit.expand, children: [
                const ColoredBox(color: C.surface),
                if (path != null && source != null) NetImage(source.image(path, postPlayVideoRect.width, postPlayVideoRect.height), fallback: const ColoredBox(color: C.surface)),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x00000000), Color(0xb3000000)],
                      stops: [0.45, 1.0],
                    ),
                  ),
                ),
              ]),
            ),
          Positioned(
            left: focused ? -(D.ring + D.ringGap) : -1.5,
            right: focused ? -(D.ring + D.ringGap) : -1.5,
            top: focused ? -(D.ring + D.ringGap) : -1.5,
            bottom: focused ? -(D.ring + D.ringGap) : -1.5,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: focused ? accent : const Color(0x33ffffff),
                    width: focused ? D.ring : 1.5,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 20,
            bottom: 20,
            child: Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                color: focused ? accent : C.surface2,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                OrielIcon(state.live ? 'play' : 'restart', size: 22, color: focused ? C.accentText : C.ink),
                const SizedBox(width: 10),
                OrielText(
                  state.live ? t('player.watchCredits') : t('player.replay'),
                  style: inter(T.caption, weight: w650, color: focused ? C.accentText : C.ink),
                ),
              ]),
            ),
          ),
        ]);
      },
    );
  }

  Widget _actions(List<Widget> buttons) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(mainAxisSize: MainAxisSize.min, spacing: 16, children: buttons),
      );

  Widget _details(PostPlayState state, bool playing) {
    final next = state.next;
    final showId = state.finished.kind == Kind.episode ? state.finished.show?.id : null;
    if (next == null) {
      final heading = state.finished.kind == Kind.episode ? clean(state.finished.show?.title) : clean(state.finished.title);
      final sub = state.finished.kind == Kind.episode
          ? entryLine(state.finished)
          : [if (state.finished.year != null) '${state.finished.year}', duration(state.finished.duration)].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
      final summary = state.finished.kind == Kind.episode ? '' : clean(state.finished.summary);
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        OrielText(heading, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(44, weight: w750, color: C.ink, height: 1.15)),
        if (sub.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: OrielText(sub, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(T.meta, color: C.ink2, height: 1.35)),
          ),
        if (summary.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: OrielText(summary, maxLines: 2, overflow: TextOverflow.ellipsis, style: inter(T.caption, color: C.ink2, height: 1.4)),
          ),
        const Spacer(),
        _actions([
          Button(icon: 'close', label: t('action.close'), group: 'postplay-actions', autofocus: true, onSelect: player.closePostPlay),
          if (showId != null) Button(icon: 'show', label: t('action.goToShow'), group: 'postplay-actions', onSelect: () => _goToShow(showId)),
        ]),
      ]);
    }

    final q = state.queue;
    final n = q != null ? position(q, next.entry) : null;
    final eyebrow = n != null ? t('player.upNextAt', {'n': n, 'total': q!.total}) : t('player.upNext');
    final sub = [entryLine(next.item), if (next.item.kind == Kind.episode) duration(next.item.duration)].where((s) => s.isNotEmpty).join(' · ');
    final summary = hidden(next.item) ? '' : clean(next.item.summary);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        OrielText(eyebrow, style: inter(T.label, weight: FontWeight.w600, color: C.ink3)),
        ValueListenableBuilder<int?>(
          valueListenable: player.postPlayIn,
          builder: (context, left, _) => left == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: OrielText(
                    '·  ${t('player.startsIn', {'n': left})}',
                    style: inter(T.label, weight: FontWeight.w600, color: AppTheme.of(context).accent, features: tabular),
                  ),
                ),
        ),
      ]),
      const SizedBox(height: 10),
      OrielText(entryTitle(next.item), maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(44, weight: w750, color: C.ink, height: 1.15)),
      if (sub.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: OrielText(sub, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(T.meta, color: C.ink2, height: 1.35)),
        ),
      if (summary.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: OrielText(summary, maxLines: 2, overflow: TextOverflow.ellipsis, style: inter(T.caption, color: C.ink2, height: 1.4)),
        ),
      const Spacer(),
      _actions([
        _PlayNowButton(playing: playing, onSelect: player.playPostPlayNext),
        if (showId != null) Button(icon: 'show', label: t('action.goToShow'), group: 'postplay-actions', onSelect: () => _goToShow(showId)),
        Button(icon: 'close', label: t('action.close'), group: 'postplay-actions', onSelect: player.closePostPlay),
      ]),
    ]);
  }
}

/// Primary Play Now pill with an animated countdown fill while auto-play is counting down.
class _PlayNowButton extends StatelessWidget {
  const _PlayNowButton({required this.playing, required this.onSelect});
  final bool playing;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) => Focusable(
        options: FocusOptions(
          group: 'postplay-actions',
          autofocus: true,
          label: t('player.playNow'),
          onSelect: onSelect,
        ),
        builder: (context, focused) {
          final accent = AppTheme.of(context).accent;
          final fg = focused ? C.accentText : C.ink;
          return Lift(
            on: focused,
            child: Container(
              height: 68,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: focused ? accent : C.surface2,
                borderRadius: BorderRadius.circular(34),
              ),
              child: Stack(alignment: Alignment.center, children: [
                Positioned.fill(
                  child: ValueListenableBuilder<int?>(
                    valueListenable: player.postPlayIn,
                    builder: (_, left, _) {
                      if (left == null) return const SizedBox.shrink();
                      final total = player.postPlayTotal.value.clamp(1, 300);
                      return CountdownFill(
                        key: ValueKey(total),
                        duration: Duration(seconds: total),
                        initial: ((total - left) / total).clamp(0.0, 1.0),
                        playing: playing,
                        color: focused ? const Color(0x33000000) : const Color(0x33ffffff),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 30),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    OrielIcon('play', size: 28, color: fg),
                    const SizedBox(width: 14),
                    OrielText(t('player.playNow'), style: inter(T.meta, weight: w650, color: fg)),
                  ]),
                ),
              ]),
            ),
          );
        },
      );
}

/// Punches a sharp PiP hole out of the opaque Post-Play background matching
/// Kodi's rectangular videowindow control.
class _PipCutoutClipper extends CustomClipper<Path> {
  const _PipCutoutClipper();

  @override
  Path getClip(Size size) => Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(Offset.zero & size)
    ..addRect(Rect.fromLTWH(pipLeft, pipTop, pipWidth, pipHeight));

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}
