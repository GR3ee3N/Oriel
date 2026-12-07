// Navigation rail on root pages: icons at
// the left edge that expand into a labelled drawer while one has focus. The
// rail has its own focus scope, so arrows on the page never land in it;
// Left at the page's edge or Back opens it on the active destination. Up
// and Down stay inside, Right returns to the page's last focus, and Select
// opens a destination. Back in the rail goes Home, or asks to exit on Home.
// Select on the profile shows its account choices in place of the destinations.

import 'package:flutter/widgets.dart';
import 'package:oriel_media/oriel_media.dart';

import '../data.dart';
import '../format.dart';
import '../frame.dart';
import '../i18n.dart';
import '../nav.dart';
import '../router.dart';
import '../session.dart';
import '../theme.dart';
import 'controls.dart';
import 'dialog.dart';
import 'icon.dart';
import 'text.dart';

final _rails = <String, bool Function()>{};

/// Move focus to the active destination of the rail on the top page.
/// Returns false on pages without one, such as details.
bool openRail() => _rails[top().scope]?.call() ?? false;

class _Destination {
  const _Destination(this.label, this.icon, this.route);
  final String label, icon;
  final AppRoute route;
}

class Rail extends StatefulWidget {
  const Rail({super.key});

  @override
  State<Rail> createState() => _RailState();
}

class _RailState extends State<Rail> with SingleTickerProviderStateMixin {
  late String page;
  late String scope;
  AppThemeData _theme = AppTheme.fallback;
  bool menu = false;
  bool _wasOpen = false;
  final _entries = <int, FocusEntry>{};
  late final _fade = AnimationController(vsync: this, value: 1);
  late final _opacity = _fade.drive(CurveTween(curve: ease));
  late final Listenable _watched = Listenable.merge([session, nav.activeScope, stack]);

  bool get _isOpen {
    final current = nav.activeScope.value;
    return current == scope || current.startsWith('$scope-account') || menu;
  }

  void _syncOpen() {
    final open = _isOpen;
    if (open == _wasOpen) return;
    _wasOpen = open;
    final d = _theme.move;
    if (open && d > Duration.zero) {
      _fade
        ..duration = d
        ..forward(from: 0.4);
    } else {
      _fade.value = 1;
    }
  }

  void _changed() {
    _entries.removeWhere((_, e) => !e.connected);
    _syncOpen();
    if (mounted) setState(() {});
  }

  void _setMenu(bool v) {
    menu = v;
    _syncOpen();
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _watched.addListener(_changed);
  }

  String? _registeredPage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _theme = AppTheme.of(context);
    page = Scope.of(context);
    scope = '$page-rail';
    if (_registeredPage != null && _registeredPage != page && identical(_rails[_registeredPage], _enter)) {
      _rails.remove(_registeredPage);
    }
    _registeredPage = page;
    _rails[page] = _enter;
    _syncOpen();
  }

  @override
  void dispose() {
    _watched.removeListener(_changed);
    _fade.dispose();
    if (_registeredPage != null && identical(_rails[_registeredPage], _enter)) _rails.remove(_registeredPage);
    super.dispose();
  }

  // Fresh entry focuses the active destination, marked autofocus below. The
  // root page stays mounted under detail pages; its rail opens only on top,
  // and not from a panel or dialog over the page.
  bool _enter() {
    if (top().scope != page || nav.activeScope.value != page) return false;
    nav.setScope(scope, fresh: true);
    return true;
  }

  void _leave() => nav.setScope(page);

  bool _step(int i, Direction d) {
    if (d == Direction.right) {
      _leave();
      return true;
    }
    if (d == Direction.left) return true;
    _entries.removeWhere((_, e) => !e.connected);
    final keys = _entries.keys.toList()..sort();
    final at = keys.indexOf(i);
    final next = d == Direction.up ? at - 1 : at + 1;
    if (next >= 0 && next < keys.length) nav.focusOn(_entries[keys[next]]!);
    return true;
  }

  List<_Destination> _destinations() => [
        _Destination(t('nav.search'), 'search', const SearchRoute()),
        _Destination(t('nav.home'), 'home', const HomeRoute()),
        if (session.hasProvider && session.provider.watchlist != null) _Destination(t('nav.watchlist'), 'watchlist', const WatchlistRoute()),
        for (final s in session.libraries) _Destination(clean(s.title), libraryIcon(s.kind), LibraryRoute(s.id, clean(s.title), s.kind)),
        if (session.playlists > 0) _Destination(t('nav.playlists'), 'playlist', const PlaylistsRoute()),
      ];

  bool _active(_Destination d) => root().route == d.route;

  void _go(_Destination d) {
    if (_active(d)) return _leave();
    if (d.route is HomeRoute) return goHome();
    tab(d.route);
  }

  bool get _hasAccountMenu => session.multiUser || session.servers.length > 1;

  @override
  Widget build(BuildContext context) {
    // The account choices hand focus back after they close, so the rail
    // stays open while they still hold it.
    final open = _isOpen;
    final destinations = _destinations();
    final settings = _Destination(t('nav.settings'), 'settings', const SettingsRoute());
    var index = 0;
    Widget item(_Destination d) {
      final i = ++index;
      final active = _active(d);
      return _RailItem(
        open: open,
        active: active,
        autofocus: active,
        label: d.label,
        onEntry: (e) => _entries[i] = e,
        onSelect: () => _go(d),
        onArrow: (dir) => _step(i, dir),
        leading: (fg) => OrielIcon(d.icon, size: 32, color: fg),
        text: (fg) => OrielText(d.label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(T.body, weight: FontWeight.w600, color: fg)),
      );
    }

    final user = session.user;
    return Scope(
      name: scope,
      child: Stack(children: [
        if (open) ...[
          const Positioned.fill(child: ColoredBox(color: Color(0x8c0b0d12))),
          BackHandler(onBack: () => root().route is HomeRoute ? askExit() : goHome()),
        ],
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: open ? 560 : 176,
          child: FadeTransition(
            opacity: _opacity,
            child: Container(
              padding: const EdgeInsets.fromLTRB(64, 64, 0, 56),
              decoration: open
                  ? const BoxDecoration(gradient: LinearGradient(colors: [C.bg, C.bg, Color(0x000b0d12)], stops: [0, 440 / 560, 1]))
                  : null,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _RailItem(
                  open: open,
                  profile: true,
                  label: user?.name ?? '',
                  onEntry: (e) => _entries[0] = e,
                  onSelect: () {
                    if (_hasAccountMenu) _setMenu(true);
                  },
                  onArrow: (dir) => _step(0, dir),
                  leading: (_) => Avatar(name: user?.name, photo: user?.photo, size: 52, fontSize: 24),
                  text: (fg) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    OrielText(user?.name ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: inter(T.body, weight: w650, color: fg, height: 1.25)),
                    OrielText(
                      session.serverName ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: inter(T.caption, weight: FontWeight.w500, color: fg == C.accentText ? fg.withValues(alpha: 0.75) : C.ink3, height: 1.25),
                    ),
                  ]),
                ),
                if (menu)
                  Expanded(child: _AccountMenu(scope: scope, onClose: () => _setMenu(false)))
                else ...[
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
                        for (final d in destinations) item(d),
                      ]),
                    ),
                  ),
                  item(settings),
                ],
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.open,
    this.active = false,
    this.autofocus = false,
    this.profile = false,
    required this.label,
    required this.onEntry,
    required this.onSelect,
    required this.onArrow,
    required this.leading,
    required this.text,
  });
  final bool open, active, autofocus, profile;
  final String label;
  final void Function(FocusEntry e) onEntry;
  final void Function() onSelect;
  final bool Function(Direction d) onArrow;
  final Widget Function(Color fg) leading, text;

  @override
  Widget build(BuildContext context) => Focusable(
        onEntry: onEntry,
        options: FocusOptions(autofocus: autofocus, label: label, onSelect: onSelect, onArrow: onArrow),
        builder: (context, focused) {
          final a = AppTheme.of(context).accent;
          final fg = focused ? C.accentText : (active ? C.ink : C.ink3);
          final labelColor = focused ? C.accentText : (active ? C.ink : C.ink2);
          return Stack(clipBehavior: Clip.none, children: [
            Container(
              width: open ? 360 : 64,
              height: 64,
              padding: open ? EdgeInsets.fromLTRB(profile ? 6 : 16, 0, 16, 0) : null,
              decoration: BoxDecoration(color: focused ? a : null, borderRadius: BorderRadius.circular(32)),
              alignment: open ? Alignment.centerLeft : Alignment.center,
              child: open
                  ? Row(children: [leading(fg), const SizedBox(width: 22), Expanded(child: text(labelColor))])
                  : leading(fg),
            ),
            if (active)
              Positioned(
                left: -16,
                top: 18,
                child: Container(width: 5, height: 28, decoration: BoxDecoration(color: a, borderRadius: BorderRadius.circular(3))),
              ),
          ]);
        },
      );
}

/// The profile switch and servers, in a focus scope of their own. Back or
/// Left closes them and returns to the profile.
class _AccountMenu extends StatelessWidget {
  const _AccountMenu({required this.scope, required this.onClose});
  final String scope;
  final void Function() onClose;

  @override
  Widget build(BuildContext context) {
    final servers = session.servers.length > 1 ? session.servers : const <ServerChoice>[];
    const line = Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 0, 16),
      child: SizedBox(width: 328, height: 2, child: ColoredBox(color: C.surface2)),
    );
    return FocusLayer(
      prefix: '$scope-account',
      portal: false,
      onBack: onClose,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            line,
            if (session.multiUser) _row(label: t('nav.switchUser'), icon: 'user', autofocus: true, onSelect: session.changeUser),
            if (session.multiUser && servers.isNotEmpty) line,
            if (servers.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 0, 12),
                child: OrielText(t('nav.servers'), style: inter(T.caption, weight: FontWeight.w600, color: C.ink3, height: 1.25)),
              ),
            for (final s in servers)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _row(
                  label: s.name,
                  detail: s.owner == null ? null : t('nav.sharedBy', {'owner': s.owner!}),
                  icon: 'server',
                  selected: s.id == session.serverId,
                  autofocus: !session.multiUser && s.id == session.serverId,
                  onSelect: () => session.chooseServer(s.id),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _row({required String label, String? detail, required String icon, bool selected = false, required bool autofocus, required void Function() onSelect}) {
    FocusEntry? entry;
    return Focusable(
      onEntry: (e) => entry = e,
      options: FocusOptions(
        autofocus: autofocus,
        label: label,
        onFocus: () => afterFrame(() {
          final e = entry;
          if (e == null || !e.connected) return;
          Scrollable.ensureVisible(e.context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
          Scrollable.ensureVisible(e.context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
        }),
        onSelect: () {
          onClose();
          onSelect();
        },
        onArrow: (d) {
          if (d == Direction.left) onClose();
          return d == Direction.left || d == Direction.right;
        },
      ),
      builder: (context, focused) {
        final a = AppTheme.of(context).accent;
        final fg = focused ? C.accentText : (selected ? C.ink : C.ink2);
        return Container(
          width: 360,
          height: detail == null ? 64 : 80,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(color: focused ? a : null, borderRadius: BorderRadius.circular(40)),
          child: Row(children: [
            OrielIcon(icon, size: 32, color: focused || selected ? fg : C.ink3),
            const SizedBox(width: 22),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                OrielText(label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(T.body, weight: FontWeight.w600, color: fg, height: 1.25)),
                if (detail != null)
                  OrielText(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    softWrap: false,
                    style: inter(T.caption, weight: FontWeight.w500, color: focused ? fg.withValues(alpha: 0.75) : C.ink3, height: 1.25),
                  ),
              ]),
            ),
            if (selected) Padding(padding: const EdgeInsets.only(left: 16), child: OrielIcon('check', size: 28, strokeWidth: 2.8, color: focused ? C.accentText : a)),
          ]),
        );
      },
    );
  }
}
