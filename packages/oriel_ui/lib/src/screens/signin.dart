// The sign-in code to enter on another device, and for servers that take
// passwords, their users and a name and password form.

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
import '../widgets/keyboard.dart';
import '../widgets/page_head.dart';
import '../widgets/text.dart';
import '../widgets/tile.dart';

class SignIn extends StatefulWidget {
  const SignIn({super.key});

  @override
  State<SignIn> createState() => _SignInState();
}

class _SignInState extends State<SignIn> {
  /// Who the password form signs in: a listed user, or anyone by name.
  String? form;

  /// The tile that opened the form takes the focus back when it closes.
  String? last;
  String error = '';

  @override
  Widget build(BuildContext context) => Stack(children: [
        const Positioned.fill(child: Backdrop()),
        if (form case final name?)
          Positioned.fill(
            child: _Credentials(
              name: name,
              onClose: () => setState(() {
                last = name;
                form = null;
              }),
            ),
          )
        else
          Positioned.fill(
            child: Stack(children: [
              BackHandler(onBack: () {
                if (session.canChangeServer) {
                  session.openAddress();
                } else if (session.users.isNotEmpty) {
                  session.changeUser();
                } else {
                  askExit();
                }
              }),
              Positioned.fill(
                child: _Code(
                  last: last,
                  error: error,
                  onError: (e) => setState(() => error = e),
                  onUser: (name) => setState(() {
                    error = '';
                    form = name;
                  }),
                ),
              ),
            ]),
          ),
      ]);
}

String _failure(Object e) => e is ServerError && e.status == 401 ? t('start.passwordWrong') : t('start.passwordFailed');

/// The sign-in code, with the server's users below when it takes passwords.
class _Code extends StatefulWidget {
  const _Code({required this.last, required this.error, required this.onError, required this.onUser});
  final String? last;
  final String error;
  final void Function(String error) onError;
  final void Function(String name) onUser;

  @override
  State<_Code> createState() => _CodeState();
}

class _CodeState extends State<_Code> {
  List<Profile>? users;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    if (session.canUsePassword) {
      session.passwordUsers().catchError((Object e) {
        log('signin: $e');
        return const <Profile>[];
      }).then((u) {
        if (mounted) setState(() => users = u);
      });
    }
  }

  /// A user without a password signs in at once.
  Future<void> _choose(Profile user) async {
    if (user.protected) return widget.onUser(user.name);
    if (busy) return;
    setState(() => busy = true);
    widget.onError('');
    try {
      await session.signInWithPassword(user.name, '');
    } catch (e) {
      log('signin: $e');
      if (mounted) widget.onError(_failure(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          final code = session.code;
          final list = users;
          final last = widget.last;
          final other = last == null ? list?.isEmpty ?? true : !(list ?? const []).any((u) => u.name == last);
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 80, horizontal: D.edge),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Mark(size: 110),
              const SizedBox(height: 36),
              OrielText(code?.title ?? '', textAlign: TextAlign.center, style: inter(T.title, weight: FontWeight.w700, height: 1.15)),
              if (code?.code != '') ...[
                Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: OrielText(code?.hint ?? '', textAlign: TextAlign.center, style: inter(30, color: C.ink2, height: 1.35)),
                ),
                Padding(
                  // Letter spacing also follows the last letter; shift it back to centre the code.
                  padding: const EdgeInsets.fromLTRB(0.25 * 160, 48, 0, 48),
                  child: OrielText(
                    code?.code ?? '····',
                    style: inter(160, weight: w750, height: 1, letterSpacing: 0.25 * 160, color: code == null ? C.text3 : AppTheme.of(context).accent),
                  ),
                ),
              ],
              if (session.canChooseServer && !session.canUsePassword && (code?.code.isNotEmpty ?? false))
                Button(icon: 'server', label: t('start.useServer'), autofocus: true, onSelect: session.openAddress),
              if (session.canUsePassword && list != null) ...[
                if (code?.code.isNotEmpty ?? false) OrielText(t('start.orPassword'), textAlign: TextAlign.center, style: inter(30, color: C.ink2, height: 1.35)),
                const SizedBox(height: 32),
                Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final (i, user) in list.indexed) ...[
                    _Tile(name: user.name, photo: user.photo, autofocus: last == null ? i == 0 : user.name == last, onSelect: () => _choose(user)),
                    const SizedBox(width: 40),
                  ],
                  _Tile(name: t('start.otherUser'), icon: 'user', autofocus: other, onSelect: () => widget.onUser('')),
                ]),
                Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: OrielText(busy ? t('start.signingIn') : widget.error, style: inter(T.body, color: busy ? C.ink2 : C.danger, height: 1.35)),
                ),
              ],
            ]),
          );
        },
      );
}

class _Tile extends StatelessWidget {
  const _Tile({required this.name, this.photo, this.icon, required this.autofocus, required this.onSelect});
  final String name;
  final String? photo, icon;
  final bool autofocus;
  final void Function() onSelect;

  @override
  Widget build(BuildContext context) => Focusable(
        options: FocusOptions(group: 'signin-users', autofocus: autofocus, label: name, onSelect: onSelect),
        builder: (context, focused) => ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 160),
          child: Column(children: [
            AnimatedScale(
              scale: focused ? AppTheme.of(context).zoom : 1,
              duration: fast,
              curve: ease,
              child: Ring(
                on: focused,
                radius: 60,
                ring: 6,
                gap: 6,
                child: icon != null
                    ? ClipOval(child: Container(width: 120, height: 120, color: C.surface3, alignment: Alignment.center, child: OrielIcon(icon!, size: 56, color: C.ink)))
                    : Avatar(name: name, photo: photo, size: 120, fontSize: 52, color: C.surface3),
              ),
            ),
            const SizedBox(height: 14),
            OrielText(name, maxLines: 1, softWrap: false, style: inter(T.body, weight: FontWeight.w600, color: focused ? C.ink : C.ink2, height: 1.35)),
          ]),
        ),
      );
}

const _small = 'abcdefghijklmnopqrstuvwxyz1234567890';
const _capitals = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890';
const _symbols = '!@#\$%^&*()-_=+[]{};:\'",.<>/?\\|`~äöüß';

enum _Keys { small, capitals, symbols }

/// User name and password on an on-screen keyboard with capitals and symbols.
class _Credentials extends StatefulWidget {
  const _Credentials({required this.name, required this.onClose});
  final String name;
  final void Function() onClose;

  @override
  State<_Credentials> createState() => _CredentialsState();
}

class _CredentialsState extends State<_Credentials> with PrivateInput<_Credentials> {
  late String name = widget.name;
  String password = '';
  late bool onName = widget.name.isEmpty;
  _Keys keys = _Keys.small;
  bool busy = false;
  String error = '';

  void _edit(String Function(String s) change) => setState(() {
        error = '';
        if (onName) {
          name = change(name);
        } else {
          password = change(password);
        }
      });

  String _less(String s) {
    final runes = s.runes.toList();
    return runes.isEmpty ? '' : String.fromCharCodes(runes.take(runes.length - 1));
  }

  Future<void> _submit() async {
    if (busy || name.trim().isEmpty) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await session.signInWithPassword(name.trim(), password);
    } catch (e) {
      log('signin: $e');
      if (mounted) {
        setState(() {
          error = _failure(e);
          password = '';
          onName = false;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _toggle(_Keys to) => setState(() => keys = keys == to ? _Keys.small : to);

  @override
  Widget build(BuildContext context) {
    final chars = switch (keys) { _Keys.small => _small, _Keys.capitals => _capitals, _Keys.symbols => _symbols };
    return Stack(children: [
      BackHandler(onBack: widget.onClose),
      Positioned(left: D.rootX, top: 72, child: PageHead(title: session.code?.title ?? '')),
      Positioned(
        left: D.rootX,
        top: 180,
        width: keyboardWidth,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          KeyField(icon: 'user', text: name, placeholder: t('start.userName'), active: onName, onSelect: () => setState(() => onName = true)),
          const SizedBox(height: 14),
          KeyField(icon: 'lock', text: '•' * password.length, placeholder: t('start.password'), active: !onName, onSelect: () => setState(() => onName = false)),
          const SizedBox(height: 20),
          KeyGrid(exact: true, keys: [
            for (final (i, k) in chars.split('').indexed) KeyCap(k, () => _edit((s) => s + k), autofocus: i == 0),
            KeyCap(t(keys == _Keys.capitals ? 'keys.small' : 'keys.capitals'), () => _toggle(_Keys.capitals), wide: true, on: keys == _Keys.capitals),
            KeyCap(t(keys == _Keys.symbols ? 'keys.small' : 'keys.symbols'), () => _toggle(_Keys.symbols), wide: true, on: keys == _Keys.symbols),
            KeyCap(t('search.delete'), () => _edit(_less), wide: true),
            KeyCap(t('search.space'), () => _edit((s) => '$s '), wide: true),
            KeyCap(t('search.clear'), () => _edit((_) => ''), wide: true),
            KeyCap(t('start.signInAction'), _submit, wide: true),
          ]),
        ]),
      ),
      if (busy || error.isNotEmpty)
        Positioned(
          left: 780,
          top: 200,
          width: 900,
          child: OrielText(busy ? t('start.signingIn') : error, style: inter(T.heading, weight: w650, height: 1.2)),
        ),
    ]);
  }
}
