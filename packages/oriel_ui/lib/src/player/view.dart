import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';

import '../frame.dart';
import '../nav.dart';

/// Effective UI layer: Kodi's mode, keeping Post-Play active after EOF while
/// its screen remains open.
enum ViewMode { browse, osd, postplay, video }

ViewMode viewModeOf(Mode mode, bool postPlay) => switch (mode) {
      Mode.video => ViewMode.video,
      Mode.osd => ViewMode.osd,
      Mode.pip => ViewMode.postplay,
      Mode.browse => postPlay ? ViewMode.postplay : ViewMode.browse,
    };

/// Keep the page, its dialogs, the player controls and Post-Play in separate
/// overlays. Kodi draws the video underneath.
class PlaybackView extends StatefulWidget {
  const PlaybackView({
    super.key,
    required this.mode,
    required this.page,
    required this.browse,
    required this.controls,
    this.postPlay = false,
    this.postPlayView,
  });

  final Mode mode;
  final bool postPlay;
  final String page;
  final Widget browse, controls;
  final Widget? postPlayView;

  @override
  State<PlaybackView> createState() => PlaybackViewState();
}

class PlaybackViewState extends State<PlaybackView> {
  ViewMode? inputView;
  String? _returnTo;
  int _seq = 0;

  ViewMode get _view => viewModeOf(widget.mode, widget.postPlay);

  @override
  void initState() {
    super.initState();
    _switchScope();
  }

  @override
  void didUpdateWidget(PlaybackView old) {
    super.didUpdateWidget(old);
    final prev = viewModeOf(old.mode, old.postPlay);
    final next = _view;
    if (prev == next && old.page == widget.page) return;
    if (prev == ViewMode.browse) _returnTo = nav.activeScope.value;
    if (old.page != widget.page) _returnTo = null;
    _switchScope();
  }

  void _switchScope() {
    final view = _view, page = widget.page;
    final seq = ++_seq;
    inputView = null;
    afterFrame(() {
      if (!mounted || _seq != seq || _view != view || widget.page != page) return;
      switch (view) {
        case ViewMode.browse:
          final remembered = _returnTo;
          nav.setScope(remembered != null && nav.hasTargets(remembered) ? remembered : (nav.topLayerFor(page) ?? page));
          _returnTo = null;
        case ViewMode.osd:
          nav.setScope('osd', fresh: true);
        case ViewMode.postplay:
          nav.setScope('postplay', fresh: true);
        case ViewMode.video:
          nav.setScope('video');
          // Wait until the display add-on has drawn the blank buffer before
          // telling the add-on it can stop drawing the overlay.
          waitForDrawn().then((_) {
            if (mounted && _seq == seq && _view == ViewMode.video && bridge.connected) bridge.send('hidden');
          });
      }
      inputView = view;
    });
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    return Stack(fit: StackFit.expand, children: [
      Visibility(visible: view == ViewMode.browse, maintainState: true, child: Overlay.wrap(child: widget.browse)),
      Visibility(visible: view == ViewMode.osd, maintainState: true, child: Overlay.wrap(child: Scope(name: 'osd', child: widget.controls))),
      if (widget.postPlayView != null)
        Visibility(visible: view == ViewMode.postplay, maintainState: true, child: Overlay.wrap(child: Scope(name: 'postplay', child: widget.postPlayView!))),
    ]);
  }
}
