import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';

import '../frame.dart';
import '../nav.dart';

/// Keep the page, its dialogs and the player controls in separate overlays.
/// Kodi draws the video underneath both.
class PlaybackView extends StatefulWidget {
  const PlaybackView({super.key, required this.mode, required this.page, required this.browse, required this.controls});
  final Mode mode;
  final String page;
  final Widget browse, controls;

  @override
  State<PlaybackView> createState() => PlaybackViewState();
}

class PlaybackViewState extends State<PlaybackView> {
  Mode? inputMode;
  String? _returnTo;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _switchScope();
  }

  @override
  void didUpdateWidget(PlaybackView old) {
    super.didUpdateWidget(old);
    if (old.mode == widget.mode && old.page == widget.page) return;
    if (old.mode == Mode.browse) _returnTo = nav.activeScope.value;
    if (old.page != widget.page) _returnTo = null;
    _switchScope();
  }

  void _switchScope() {
    final mode = widget.mode, page = widget.page;
    final seq = ++_seq;
    inputMode = null;
    afterFrame(() {
      if (!mounted || _seq != seq || widget.mode != mode || widget.page != page) return;
      switch (mode) {
        case Mode.browse:
          final remembered = _returnTo;
          nav.setScope(remembered != null && nav.hasTargets(remembered) ? remembered : (nav.topLayerFor(page) ?? page));
          _returnTo = null;
        case Mode.osd:
          nav.setScope('osd', fresh: true);
        case Mode.video:
          nav.setScope('video');
          // Wait until the display add-on has drawn the blank buffer before
          // telling the add-on it can stop drawing the overlay.
          waitForDrawn().then((_) {
            if (mounted && _seq == seq && widget.mode == Mode.video && bridge.connected) bridge.send('hidden');
          });
      }
      inputMode = mode;
    });
  }

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        Visibility(visible: widget.mode == Mode.browse, maintainState: true, child: Overlay.wrap(child: widget.browse)),
        Visibility(visible: widget.mode == Mode.osd, maintainState: true, child: Overlay.wrap(child: Scope(name: 'osd', child: widget.controls))),
      ]);
}
