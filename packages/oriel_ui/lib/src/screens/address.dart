// The server's address, typed on an on-screen keyboard like Search's, or one
// of the servers found on the box's network.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../data.dart';
import '../frame.dart';
import '../i18n.dart';
import '../nav.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/backdrop.dart';
import '../widgets/controls.dart';
import '../widgets/keyboard.dart';
import '../widgets/page_head.dart';
import '../widgets/text.dart';

const _keys = 'abcdefghijklmnopqrstuvwxyz1234567890.:/-';

/// Servers can start after the screen opens, so the search repeats.
const _searchEvery = Duration(seconds: 10);

final _scheme = RegExp(r'^https?://');

/// Host and port of a server's first address, for its button.
String _where(FoundServer server) => (server.addresses.firstOrNull ?? '').replaceFirst(_scheme, '');

class Address extends StatefulWidget {
  const Address({super.key});

  @override
  State<Address> createState() => _AddressState();
}

class _AddressState extends State<Address> {
  String text = '';
  bool busy = false;
  String error = '';

  /// Servers found so far, in the order they first answered.
  final _found = <String, FoundServer>{};
  Timer? _timer;
  StreamSubscription<FoundServer>? _search;
  FocusEntry? _firstKey, _firstServer;

  @override
  void initState() {
    super.initState();
    _find();
    _timer = Timer.periodic(_searchEvery, (_) => _find());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _search?.cancel();
    super.dispose();
  }

  void _find() {
    if (_search != null) return;
    _search = session.findServers().listen(
      (server) {
        if (!mounted) return;
        final first = _found.isEmpty;
        setState(() => _found[server.id] = server);
        // The first server found takes the focus until the user starts typing.
        if (first && text.isEmpty) {
          afterFrame(() {
            final to = _firstServer;
            if (mounted && to != null && nav.current.value == _firstKey) nav.focusOn(to);
          });
        }
      },
      onError: (Object e) => log('address: $e'),
      onDone: () => _search = null,
    );
  }

  Future<void> _attempt(Future<void> Function() step) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await step();
    } catch (e) {
      log('address: $e');
      if (mounted) {
        setState(() => error = e is SessionMessage ? e.message : t('address.failed'));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _insert(String char) => setState(() {
        error = '';
        text += char;
      });

  void _delete() => setState(() {
        error = '';
        text = text.isEmpty ? '' : text.substring(0, text.length - 1);
      });

  void _clear() => setState(() {
        error = '';
        text = '';
      });

  void _submit() {
    if (text.trim().isNotEmpty) _attempt(() => session.setAddress(text));
  }

  @override
  Widget build(BuildContext context) {
    final servers = _found.values.toList();
    return Stack(children: [
      const Positioned.fill(child: Backdrop()),
      BackHandler(onBack: () {
        if (session.canReturnToSignIn) {
          _attempt(session.useOnlineSignIn);
        } else {
          askExit();
        }
      }),
      Positioned(left: D.rootX, top: 72, child: PageHead(title: t('address.title'))),
      Positioned(
        left: D.rootX,
        top: 200,
        width: keyboardWidth,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          KeyField(icon: 'server', text: text, placeholder: t('address.placeholder')),
          const SizedBox(height: 20),
          KeyGrid(keys: [
            for (final k in _keys.split(''))
              KeyCap(k, () => _insert(k), autofocus: k == 'a', onEntry: k == 'a' ? (e) => _firstKey = e : null),
            KeyCap(t('search.delete'), _delete, wide: true),
            KeyCap(t('search.clear'), _clear, wide: true),
            KeyCap(t('address.connect'), _submit, wide: true),
          ]),
        ]),
      ),
      Positioned(
        left: 780,
        top: 200,
        width: 900,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (servers.isNotEmpty) ...[
            OrielText(t('address.found'), style: inter(T.meta, weight: FontWeight.w600, color: C.ink2)),
            for (final (i, server) in servers.indexed)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Button(
                  icon: 'server',
                  label: server.name,
                  sub: _where(server),
                  group: 'found',
                  onEntry: i == 0 ? (e) => _firstServer = e : null,
                  onSelect: () => _attempt(() => session.setFoundServer(server)),
                ),
              ),
          ],
          if (busy || error.isNotEmpty) ...[
            if (servers.isNotEmpty) const SizedBox(height: 32),
            OrielText(busy ? t('address.checking') : error, style: inter(T.heading, weight: w650, height: 1.2)),
          ] else if (servers.isEmpty)
            KeyHint(t('address.hint')),
          if (session.canReturnToSignIn)
            Padding(
              padding: const EdgeInsets.only(top: 32),
              child: Button(icon: 'user', label: t('address.useCode'), onSelect: () => _attempt(session.useOnlineSignIn)),
            ),
        ]),
      ),
    ]);
  }
}
