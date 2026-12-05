// Covers startup with the mark, status and activity bar until Home is
// ready, then fades out. Connection and sign-in errors use the same screen
// with retry controls.

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../config.dart';
import '../data.dart';
import '../i18n.dart';
import '../nav.dart';
import '../router.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/backdrop.dart';
import '../widgets/controls.dart';
import '../widgets/icon.dart';
import '../widgets/panel.dart';
import '../widgets/text.dart';

// Reveal Home after this timeout even if artwork or server responses are delayed.
const _waitForHome = Duration(seconds: 5);

/// The splash's button style, plainer than the pill buttons elsewhere.
class _SplashButton extends StatelessWidget {
  const _SplashButton({required this.label, required this.onSelect, this.autofocus = false});
  final String label;
  final void Function() onSelect;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => Focusable(
        options: FocusOptions(autofocus: autofocus, label: label, onSelect: onSelect),
        builder: (context, focused) => Lift(
          on: focused,
          child: Container(
            height: 64,
            padding: const EdgeInsets.symmetric(horizontal: 32),
            decoration: BoxDecoration(color: focused ? AppTheme.of(context).accent : C.bgRaise2, borderRadius: BorderRadius.circular(8)),
            alignment: Alignment.center,
            child: OrielText(label, style: inter(T.body, weight: FontWeight.w600, color: focused ? C.accentText : C.text)),
          ),
        ),
      );
}

class Splash extends StatefulWidget {
  const Splash({super.key, required this.child});
  final Widget child;

  @override
  State<Splash> createState() => _SplashState();
}

class _SplashState extends State<Splash> {
  bool timedOut = false;
  Timer? _timer;
  Phase? _phase;
  late bool mounted_ = _wanted();
  bool leaving = false;
  bool choosing = false;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    session.addListener(_update);
    homeReady.addListener(_update);
    stack.addListener(_update);
    _update(notify: false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = AppTheme.of(context).reduceMotion;
    if (_reduceMotion && leaving) {
      leaving = false;
      mounted_ = false;
    }
  }

  @override
  void dispose() {
    session.removeListener(_update);
    homeReady.removeListener(_update);
    stack.removeListener(_update);
    _timer?.cancel();
    super.dispose();
  }

  bool _wanted() {
    final phase = session.phase;
    if (phase == Phase.loading || phase == Phase.connecting || phase == Phase.error) return true;
    return phase == Phase.ready && root().route is HomeRoute && !homeReady.value && !timedOut;
  }

  void _update({bool notify = true}) {
    final wasMounted = mounted_;
    if (session.phase != _phase) {
      _phase = session.phase;
      _timer?.cancel();
      _timer = null;
      timedOut = false;
      if (_phase == Phase.ready) {
        _timer = Timer(_waitForHome, () {
          timedOut = true;
          _update();
        });
      }
    }
    final want = _wanted();
    if (!want) {
      _timer?.cancel();
      _timer = null;
    }
    // Keep the splash mounted until its fade finishes.
    if (want) {
      leaving = false;
      mounted_ = true;
    } else if (mounted_ && _reduceMotion) {
      leaving = false;
      mounted_ = false;
    } else if (mounted_ && !leaving) {
      leaving = true;
    }
    if (notify && mounted && (mounted_ || wasMounted)) setState(() {});
  }

  String _status() => switch (session.phase) {
        Phase.connecting => session.connectingTo != null ? t('start.connecting', {'server': session.connectingTo!}) : t('start.connectingAny'),
        Phase.ready => t('start.loading'),
        _ => t('start.starting'),
      };

  @override
  Widget build(BuildContext context) {
    final user = session.user;
    final error = session.phase == Phase.error;
    return Stack(fit: StackFit.expand, children: [
      Offstage(offstage: mounted_ && !leaving, child: widget.child),
      if (mounted_)
        AnimatedOpacity(
          opacity: leaving ? 0 : 1,
          duration: const Duration(milliseconds: 450),
          onEnd: () {
            if (leaving) setState(() => mounted_ = false);
          },
          child: Stack(children: [
            const Positioned.fill(child: Backdrop()),
            Positioned.fill(
              top: 340,
              child: Column(children: [
                // Matches Kodi's startup mark: 168 px at (876, 340) in oriel-main.xml.
                const Mark(size: 168),
                _In(
                  delay: 120,
                  ms: 700,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 28),
                    child: OrielText(appConfig.product, style: inter(56, weight: w750, letterSpacing: -0.02 * 56, height: 1.15)),
                  ),
                ),
                if (error) ...[
                  Padding(padding: const EdgeInsets.only(top: 48), child: OrielText(t('start.failed'), style: inter(40, weight: FontWeight.w700, height: 1.15))),
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1100),
                      child: OrielText(session.error ?? '', textAlign: TextAlign.center, style: inter(T.body, color: C.text2, height: 1.35)),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      _SplashButton(label: t('action.retry'), autofocus: true, onSelect: session.retry),
                      if (session.servers.length > 1) ...[
                        const SizedBox(width: 20),
                        _SplashButton(label: t('start.chooseServer'), onSelect: () => setState(() => choosing = true)),
                      ],
                    ]),
                  ),
                ] else ...[
                  if (user != null && session.phase != Phase.loading)
                    _In(
                      ms: 500,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 40),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Avatar(name: user.name, photo: user.photo, size: 56, fontSize: 26, color: C.bgRaise2),
                          const SizedBox(width: 16),
                          OrielText(t('start.welcome', {'user': user.name}), style: inter(T.body, weight: FontWeight.w600)),
                        ]),
                      ),
                    ),
                  Padding(padding: const EdgeInsets.only(top: 24), child: OrielText(_status(), style: inter(T.fsMeta, color: C.text2, height: 1.35))),
                  const Padding(padding: EdgeInsets.only(top: 22), child: _Bar()),
                ],
              ]),
            ),
            if (choosing)
              ServerPicker(onClose: () => setState(() => choosing = false)),
          ]),
        ),
    ]);
  }
}

/// Fades and lifts its child in on first mount.
class _In extends StatefulWidget {
  const _In({required this.child, required this.ms, this.delay = 0});
  final Widget child;
  final int ms, delay;

  @override
  State<_In> createState() => _InState();
}

class _InState extends State<_In> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: Duration(milliseconds: widget.ms + widget.delay));
  late final _curve = CurvedAnimation(
    parent: _c,
    curve: widget.delay > 0 ? Interval(widget.delay / (widget.ms + widget.delay), 1, curve: ease) : ease,
  );
  late final _scale = _curve.drive(Tween(begin: 0.96, end: 1.0));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppTheme.of(context).reduceMotion) {
      _c.value = 1;
    } else if (!_started) {
      _started = true;
      _c.forward();
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (AppTheme.of(context).reduceMotion) return widget.child;
    return FadeTransition(
      opacity: _curve,
      child: ScaleTransition(
        scale: _scale,
        child: AnimatedBuilder(
          animation: _curve,
          builder: (_, child) => Transform.translate(offset: Offset(0, 16 * (1 - _curve.value)), child: child),
          child: widget.child,
        ),
      ),
    );
  }
}

/// The indeterminate activity bar.
class _Bar extends StatefulWidget {
  const _Bar();

  @override
  State<_Bar> createState() => _BarState();
}

class _BarState extends State<_Bar> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300));

  late final position = _c.drive(CurveTween(curve: Curves.easeInOut)).drive(
    Tween(begin: const Offset(-1, 0), end: const Offset(2.9, 0)),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppTheme.of(context).reduceMotion) {
      _c.stop();
      _c.value = 0.5;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: Container(
            width: 280,
            height: 4,
            color: const Color(0x1fffffff),
            alignment: Alignment.centerLeft,
            child: SlideTransition(
              position: position,
              child: Container(width: 280 * 0.35, height: 4, decoration: BoxDecoration(color: AppTheme.of(context).accent, borderRadius: BorderRadius.circular(2))),
            ),
          ),
        ),
      );
}
