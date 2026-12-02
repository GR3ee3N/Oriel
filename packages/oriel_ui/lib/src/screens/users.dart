// The profile picker and PIN pad.

import 'dart:async';

import '../ui.dart';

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

  Future<void> _choose(Profile user, [String? pin]) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await pickUser(user, pin);
    } catch (e) {
      log('users: $e');
      if (mounted) setState(() => error = e is ServerError && (e.status == 401 || e.status == 403) ? t('start.pinWrong') : t('start.pinFailed'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Stack(children: [
        const Positioned.fill(child: Backdrop()),
        // Back returns to the library during a profile switch, or exits at
        // startup when no library session exists.
        BackHandler(onBack: () {
          if (!keepUser()) askExit();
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
                      onCancel: () => setState(() {
                        error = '';
                        asking = null;
                      }),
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
      Text(t('start.whoWatching'), style: inter(T.title, weight: FontWeight.w700, height: 1.15)),
      const SizedBox(height: 72),
      Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (i, user) in users.indexed)
          Padding(
            padding: EdgeInsets.only(left: i > 0 ? 56 : 0),
            child: _User(
              user: user,
              // Focus the last profile, falling back to the first.
              autofocus: last ? user.id == session.lastUser : i == 0,
              onSelect: () => user.protected ? setState(() => asking = user) : _choose(user),
            ),
          ),
        if (session.canAddUser)
          Padding(
            padding: const EdgeInsets.only(left: 56),
            child: _User(user: Profile(id: '', name: t('start.addUser')), add: true, autofocus: false, onSelect: addUser),
          ),
      ]),
      Padding(padding: const EdgeInsets.only(top: 24), child: Text(error, style: inter(T.body, color: C.danger, height: 1.35))),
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
            AnimatedScale(
              scale: focused ? zoom : 1,
              duration: fast,
              curve: ease,
              child: Ring(
                on: focused,
                radius: 90,
                ring: 6,
                gap: 6,
                child: add
                    ? ClipOval(child: Container(width: 180, height: 180, color: C.surface3, alignment: Alignment.center, child: Text('+', style: inter(76, weight: w750, color: C.ink))))
                    : Avatar(name: user.name, photo: user.photo, size: 180, fontSize: 76, color: C.surface3),
              ),
            ),
            const SizedBox(height: 20),
            Text(user.name, style: inter(T.body, weight: FontWeight.w600, color: focused ? C.ink : C.ink2, height: 1.35)),
            const SizedBox(height: 20),
            SizedBox(
              height: T.caption * 1.35,
              child: user.protected ? Text(t('start.pin'), style: inter(T.caption, color: C.ink3, height: 1.35)) : null,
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
  String _scope = 'main';
  Timer? _shake;
  late final void Function() _removeKey;
  late final _shaker = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    // Accept digit keys directly from the remote.
    _removeKey = onKey((a) {
      if (!isDigit(a) || nav.activeScope.value != _scope) return false;
      _press(a);
      return true;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = Scope.of(context);
  }

  @override
  void didUpdateWidget(PinPad old) {
    super.didUpdateWidget(old);
    // Keep rejected PIN dots visible through the shake, then clear them for retry.
    if (widget.error.isNotEmpty && widget.error != old.error) {
      wrong = true;
      _shaker.forward(from: 0);
      _shake?.cancel();
      _shake = Timer(const Duration(milliseconds: 420), () {
        if (mounted) setState(() {
          wrong = false;
          pin = '';
        });
      });
    }
    if (widget.busy && !_pulse.isAnimating) _pulse.repeat();
    if (!widget.busy) _pulse.reset();
  }

  @override
  void dispose() {
    _removeKey();
    _shake?.cancel();
    _shaker.dispose();
    _pulse.dispose();
    super.dispose();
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

  // The rejected PIN's shake: a decaying side-to-side offset.
  double _offset(double t) {
    const keys = [(0.0, 0.0), (0.2, -18.0), (0.4, 14.0), (0.6, -9.0), (0.8, 5.0), (1.0, 0.0)];
    for (var i = 1; i < keys.length; i++) {
      if (t <= keys[i].$1) {
        final (t0, v0) = keys[i - 1];
        final (t1, v1) = keys[i];
        return v0 + (v1 - v0) * Curves.ease.transform((t - t0) / (t1 - t0));
      }
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    const keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', 'cancel', '0', 'del'];
    return BackHandler(
      onBack: widget.onCancel,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Avatar(name: widget.user.name, photo: widget.user.photo, size: 112, fontSize: 48, color: C.bgRaise3),
        Padding(padding: const EdgeInsets.only(top: 20), child: Text(widget.user.name, style: inter(T.title, weight: FontWeight.w700, height: 1.15))),
        Padding(padding: const EdgeInsets.only(top: 6), child: Text(t('start.pinPrompt'), style: inter(T.meta, color: C.ink2, height: 1.35))),
        Padding(
          padding: const EdgeInsets.only(top: 36, bottom: 40),
          child: AnimatedBuilder(
            animation: Listenable.merge([_shaker, _pulse]),
            builder: (_, _) => Transform.translate(
              offset: Offset(wrong ? _offset(_shaker.value) : 0, 0),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (var i = 0; i < _pinLength; i++)
                  Padding(
                    padding: EdgeInsets.only(left: i > 0 ? 28 : 0),
                    child: Opacity(
                      opacity: widget.busy ? 1 - 0.65 * Curves.easeInOut.transform(1 - ((((_pulse.value * 900 - i * 150) % 900) / 450) - 1).abs()) : 1,
                      child: AnimatedContainer(
                        duration: fast,
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i < pin.length ? C.text : null,
                          border: Border.all(width: 3, color: wrong ? C.danger : (i < pin.length ? C.text : C.text2)),
                        ),
                      ),
                    ),
                  ),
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
                builder: (context, focused) => ValueListenableBuilder(
                  valueListenable: accent,
                  builder: (_, a, _) {
                    final fg = focused ? C.accentText : C.text;
                    return Container(
                      width: 150,
                      height: 88,
                      decoration: BoxDecoration(color: focused ? a : C.surface2, borderRadius: BorderRadius.circular(12)),
                      alignment: Alignment.center,
                      child: k == 'del'
                          ? Icon('backspace', size: 44, color: fg)
                          : Text(k == 'cancel' ? t('action.cancel') : k, style: inter(k == 'cancel' ? T.caption : 40, weight: FontWeight.w600, color: fg, features: tabular)),
                    );
                  },
                ),
              ),
          ]),
        ),
        Padding(padding: const EdgeInsets.only(top: 24), child: Text(widget.error, style: inter(T.body, color: C.danger, height: 1.35))),
      ]),
    );
  }
}
