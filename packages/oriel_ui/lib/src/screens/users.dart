// The profile picker and PIN pad.

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../data.dart';
import '../i18n.dart';
import '../keys.dart';
import '../nav.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/backdrop.dart';
import '../widgets/controls.dart';
import '../widgets/icon.dart';
import '../widgets/text.dart';
import '../widgets/tile.dart';

const _pinLength = 4;

class Users extends StatefulWidget {
  const Users({super.key});

  @override
  State<Users> createState() => _UsersState();
}

class _UsersState extends State<Users> {
  late Profile? asking = session.users.length == 1 && session.users.single.protected ? session.users.single : null;
  bool busy = false;
  String error = '';
  int _attempt = 0;
  Cancel? _pick;

  @override
  void initState() {
    super.initState();
    session.addListener(_onSession);
  }

  @override
  void dispose() {
    session.removeListener(_onSession);
    _pick?.cancel();
    super.dispose();
  }

  void _onSession() {
    if (!mounted) return;
    setState(() {
      if (asking != null && !session.users.any((u) => u.id == asking!.id)) {
        _pick?.cancel();
        _attempt++;
        busy = false;
        error = '';
        asking = null;
      }
    });
  }

  void _cancelPin() {
    _pick?.cancel();
    _pick = null;
    _attempt++;
    setState(() {
      busy = false;
      error = '';
      asking = null;
    });
  }

  Future<void> _choose(Profile user, [String? pin]) async {
    if (busy) return;
    final attempt = ++_attempt;
    final cancel = _pick = Cancel();
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await session.pickUser(user, pin, cancel);
    } catch (e) {
      log('users: $e');
      if (mounted && attempt == _attempt) {
        setState(() {
          error = switch (e) {
            SessionMessage(:final message) => message,
            ServerError(status: 401 || 403) when pin != null => t('start.pinWrong'),
            _ => t(pin == null ? 'start.signInFailed' : 'start.pinFailed'),
          };
        });
      }
    } finally {
      if (mounted && attempt == _attempt) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Stack(children: [
        const Positioned.fill(child: Backdrop()),
        // Back returns to the library during a profile switch, or exits at
        // startup when no library session exists.
        BackHandler(onBack: () {
          if (!session.keepUser()) askExit();
        }),
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 80, horizontal: D.edge),
            child: Center(
              child: asking != null
                  ? PinPad(
                      key: ValueKey(asking!.id),
                      user: asking!,
                      busy: busy,
                      error: error,
                      onDone: (pin) => _choose(asking!, pin),
                      onCancel: _cancelPin,
                    )
                  : _picker(),
            ),
          ),
        ),
      ]);

  Widget _picker() {
    final users = session.users;
    final last = users.any((u) => u.id == session.lastUser);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      OrielText(t('start.whoWatching'), style: inter(T.title, weight: FontWeight.w700, height: 1.15)),
      const SizedBox(height: 72),
      Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, spacing: 56, children: [
        for (final (i, user) in users.indexed)
          _User(
            user: user,
            // Focus the last profile, falling back to the first.
            autofocus: last ? user.id == session.lastUser : i == 0,
            onSelect: () => user.protected ? setState(() => asking = user) : _choose(user),
          ),
        if (session.canAddUser) _User(user: Profile(id: '', name: t('start.addUser')), add: true, autofocus: false, onSelect: session.addUser),
      ]),
      Padding(padding: const EdgeInsets.only(top: 24), child: OrielText(error, style: inter(T.body, color: C.danger, height: 1.35))),
    ]);
  }
}

class _User extends StatelessWidget {
  const _User({required this.user, required this.autofocus, required this.onSelect, this.add = false});
  final Profile user;
  final bool autofocus;

  /// The tile that signs in another person.
  final bool add;
  final void Function() onSelect;

  @override
  Widget build(BuildContext context) => Focusable(
        options: FocusOptions(autofocus: autofocus, label: user.name, onSelect: onSelect),
        builder: (context, focused) => SizedBox(
          width: 220,
          child: Column(children: [
            Lift(
              on: focused,
              child: Ring(
                on: focused,
                radius: 90,
                ring: 6,
                gap: 6,
                child: add
                    ? Container(width: 180, height: 180, decoration: const BoxDecoration(color: C.surface3, shape: BoxShape.circle), alignment: Alignment.center, child: OrielText('+', style: inter(76, weight: w750, color: C.ink)))
                    : Avatar(name: user.name, photo: user.photo, size: 180, fontSize: 76, color: C.surface3),
              ),
            ),
            const SizedBox(height: 20),
            OrielText(user.name, style: inter(T.body, weight: FontWeight.w600, color: focused ? C.ink : C.ink2, height: 1.35)),
            const SizedBox(height: 20),
            SizedBox(
              height: T.caption * 1.35,
              child: user.protected ? OrielText(t('start.pin'), style: inter(T.caption, color: C.ink3, height: 1.35)) : null,
            ),
          ]),
        ),
      );
}

class PinPad extends StatefulWidget {
  const PinPad({super.key, required this.user, required this.busy, required this.error, required this.onDone, required this.onCancel});
  final Profile user;
  final bool busy;
  final String error;
  final void Function(String pin) onDone;
  final void Function() onCancel;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> with TickerProviderStateMixin, PrivateInput<PinPad> {
  String pin = '';
  bool wrong = false;
  AppThemeData _theme = AppTheme.fallback;
  late final _shaker = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  late final _shakeX = _shaker.drive(_shakeOffset);
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  late final Listenable _dotsAnim = Listenable.merge([_shaker, _pulse]);

  static final _shakeOffset = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.0, end: -18.0).chain(CurveTween(curve: Curves.ease)), weight: 1),
    TweenSequenceItem(tween: Tween(begin: -18.0, end: 14.0).chain(CurveTween(curve: Curves.ease)), weight: 1),
    TweenSequenceItem(tween: Tween(begin: 14.0, end: -9.0).chain(CurveTween(curve: Curves.ease)), weight: 1),
    TweenSequenceItem(tween: Tween(begin: -9.0, end: 5.0).chain(CurveTween(curve: Curves.ease)), weight: 1),
    TweenSequenceItem(tween: Tween(begin: 5.0, end: 0.0).chain(CurveTween(curve: Curves.ease)), weight: 1),
  ]);

  @override
  void initState() {
    super.initState();
    _shaker.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() {
          wrong = false;
          pin = '';
        });
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _theme = AppTheme.of(context);
    if (_theme.reduceMotion && _pulse.isAnimating) _pulse.reset();
  }

  @override
  void didUpdateWidget(PinPad old) {
    super.didUpdateWidget(old);
    // Keep rejected PIN dots visible through the shake, then clear them for retry.
    if (widget.error.isNotEmpty && widget.error != old.error) {
      wrong = true;
      _shaker.forward(from: 0);
    }
    if (widget.busy && !_theme.reduceMotion && !_pulse.isAnimating) _pulse.repeat();
    if (!widget.busy || _theme.reduceMotion) _pulse.reset();
  }

  @override
  void dispose() {
    _shaker.dispose();
    _pulse.dispose();
    super.dispose();
  }

  // Accept digit keys directly from the remote while the PIN pad's scope is active.
  bool _onKey(RemoteKey key) {
    final d = key.digit;
    if (d == null) return false;
    _press(d);
    return true;
  }

  void _press(String key) {
    if (key == 'cancel') return widget.onCancel();
    // Keep all four dots filled while the account service checks the PIN.
    if (widget.busy || wrong) return;
    if (key == 'del') return setState(() => pin = pin.isEmpty ? pin : pin.substring(0, pin.length - 1));
    final next = (pin + key).length > _pinLength ? pin : pin + key;
    setState(() => pin = next);
    if (next.length == _pinLength) widget.onDone(next);
  }

  double _dotAlpha(int i) {
    if (!widget.busy) return 1;
    if (_theme.reduceMotion) return 0.65;
    final phase = ((_pulse.value * 900 - i * 150) % 900) / 450;
    return 1 - 0.65 * Curves.easeInOut.transform(1 - (phase - 1).abs());
  }

  @override
  Widget build(BuildContext context) {
    const keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', 'cancel', '0', 'del'];
    return KeyHandler(
      onKey: _onKey,
      child: BackHandler(
        onBack: widget.onCancel,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Avatar(name: widget.user.name, photo: widget.user.photo, size: 112, fontSize: 48, color: C.bgRaise3),
        Padding(padding: const EdgeInsets.only(top: 20), child: OrielText(widget.user.name, style: inter(T.title, weight: FontWeight.w700, height: 1.15))),
        Padding(padding: const EdgeInsets.only(top: 6), child: OrielText(t('start.pinPrompt'), style: inter(T.meta, color: C.ink2, height: 1.35))),
        Padding(
          padding: const EdgeInsets.only(top: 36, bottom: 40),
          child: AnimatedBuilder(
            animation: _dotsAnim,
            builder: (_, _) => Transform.translate(
              offset: Offset(wrong && !_theme.reduceMotion ? _shakeX.value : 0, 0),
              child: Row(mainAxisSize: MainAxisSize.min, spacing: 28, children: [
                for (var i = 0; i < _pinLength; i++)
                  () {
                    final filled = i < pin.length;
                    final alpha = _dotAlpha(i);
                    return Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: filled ? C.text.withValues(alpha: alpha) : null,
                        border: filled && !wrong ? null : Border.all(width: 3, color: (wrong ? C.danger : C.text2).withValues(alpha: alpha)),
                      ),
                    );
                  }(),
              ]),
            ),
          ),
        ),
        SizedBox(
          width: 150 * 3 + 16 * 2,
          child: Wrap(spacing: 16, runSpacing: 16, children: [
            for (final k in keys)
              Focusable(
                options: FocusOptions(autofocus: k == '1', label: k, onSelect: () => _press(k)),
                builder: (context, focused) {
                  final fg = focused ? C.accentText : C.text;
                  return Container(
                    width: 150,
                    height: 88,
                    decoration: BoxDecoration(color: focused ? AppTheme.of(context).accent : C.surface2, borderRadius: BorderRadius.circular(12)),
                    alignment: Alignment.center,
                    child: k == 'del'
                        ? OrielIcon('backspace', size: 44, color: fg)
                        : OrielText(k == 'cancel' ? t('action.cancel') : k, style: inter(k == 'cancel' ? T.caption : 40, weight: FontWeight.w600, color: fg, features: tabular)),
                  );
                },
              ),
          ]),
        ),
        Padding(padding: const EdgeInsets.only(top: 24), child: OrielText(widget.error, style: inter(T.body, color: C.danger, height: 1.35))),
      ]),
      ),
    );
  }
}
