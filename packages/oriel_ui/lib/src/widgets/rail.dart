// Navigation rail on root pages: icons at
// the left edge that expand into a labelled drawer while one has focus. The
// rail has its own focus scope, so arrows on the page never land in it;
// Left at the page's edge or Back opens it on the active destination. Up
// and Down stay inside, Right returns to the page's last focus, and Select
// opens a destination. Back in the rail goes Home, or asks to exit on Home.
// Select on the profile opens its account choices in a popup under it.

import '../ui.dart';

bool Function()? _opener;

/// Move focus to the active destination of the rail on the top page.
/// Returns false on pages without one, such as details.
bool openRail() => _opener?.call() ?? false;

class _Destination {
  const _Destination(this.label, this.icon, this.route);
  final String label, icon;
  final Route route;
}

bool _sameRoot(Route a, Route b) {
  if (a.runtimeType != b.runtimeType) return false;
  return a is! LibraryRoute || (b is LibraryRoute && a.section == b.section);
}

class Rail extends StatefulWidget {
  const Rail({super.key});

  @override
  State<Rail> createState() => _RailState();
}

class _RailState extends State<Rail> with SingleTickerProviderStateMixin {
  late String page;
  late String scope;
  bool menu = false;
  bool _wasOpen = false;
  final _entries = <int, FocusEntry>{};
  late final _fade = AnimationController(vsync: this, value: 1);
  late final _opacity = _fade.drive(CurveTween(curve: ease));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    page = Scope.of(context);
    scope = '$page-rail';
    _opener = _enter;
  }

  @override
  void dispose() {
    _fade.dispose();
    if (_opener == _enter) _opener = null;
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
    final keys = _entries.keys.toList()..sort();
    final at = keys.indexOf(i);
    final next = d == Direction.up ? at - 1 : at + 1;
    if (next >= 0 && next < keys.length) nav.focusOn(_entries[keys[next]]!);
    return true;
  }

  List<_Destination> _destinations() => [
        _Destination(t('nav.search'), 'search', const SearchRoute()),
        _Destination(t('nav.home'), 'home', const HomeRoute()),
        if (provider().watchlist != null) _Destination(t('nav.watchlist'), 'watchlist', const WatchlistRoute()),
        for (final s in session.libraries) _Destination(clean(s.title), libraryIcon(s.kind.name), LibraryRoute(s.id, clean(s.title), s.kind.name)),
        if (session.playlists > 0) _Destination(t('nav.playlists'), 'playlist', const PlaylistsRoute()),
      ];

  bool _active(_Destination d) => _sameRoot(root().route, d.route);

  void _go(_Destination d) {
    if (_active(d)) return _leave();
    if (d.route is HomeRoute) return goHome();
    tab(d.route);
  }

  List<({String label, String value, String icon})> _accountOptions() => [
        if (session.multiUser) (label: t('nav.switchUser'), value: 'users', icon: 'user'),
        if (session.servers.length > 1)
          for (final o in serverOptions()) (label: o.label, value: 'server:${o.value}', icon: 'server'),
      ];

  void _onAccount(String value) {
    setState(() => menu = false);
    if (value == 'users') {
      changeUser();
    } else {
      chooseServer(value.substring('server:'.length));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([session, nav.activeScope, stack]),
        builder: (context, _) {
          // The account choices hand focus back after they close, so the rail
          // stays open while they still hold it.
          final current = nav.activeScope.value;
          final open = current == scope || current.startsWith('$scope-account') || menu;
          if (open != _wasOpen) {
            _wasOpen = open;
            if (open && move > Duration.zero) {
              _fade
                ..duration = move
                ..forward(from: 0.4);
            } else {
              _fade.value = 1;
            }
          }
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
              leading: (fg) => Icon(d.icon, size: 32, color: fg),
              text: (fg) => Text(d.label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(T.body, weight: FontWeight.w600, color: fg)),
            );
          }

          final user = session.user;
          return Positioned.fill(
            child: Scope(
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
                            if (_accountOptions().isNotEmpty) setState(() => menu = true);
                          },
                          onArrow: (dir) => _step(0, dir),
                          leading: (_) => Avatar(name: user?.name, photo: user?.photo, size: 52, fontSize: 24),
                          text: (fg) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(user?.name ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: inter(T.body, weight: w650, color: fg, height: 1.25)),
                            Opacity(
                              opacity: fg == C.accentText ? 0.75 : 1,
                              child: Text(session.serverName ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: inter(T.caption, weight: FontWeight.w500, color: fg == C.accentText ? fg : C.ink3, height: 1.25)),
                            ),
                          ]),
                        ),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                              for (final (i, d) in destinations.indexed) Padding(padding: EdgeInsets.only(top: i > 0 ? 8 : 0), child: item(d)),
                            ]),
                          ),
                        ),
                        item(settings),
                      ]),
                    ),
                  ),
                ),
                if (menu)
                  _AccountMenu(
                    scope: scope,
                    options: _accountOptions(),
                    selected: 'server:${session.serverId}',
                    onChoose: _onAccount,
                    onClose: () => setState(() => menu = false),
                  ),
              ]),
            ),
          );
        },
      );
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
        builder: (context, focused) => ValueListenableBuilder(
          valueListenable: accent,
          builder: (_, a, _) {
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
        ),
      );
}

/// Account choices under the profile entry, in a focus scope of their own.
/// Back or Left closes them and returns to the profile.
class _AccountMenu extends StatelessWidget {
  const _AccountMenu({required this.scope, required this.options, required this.selected, required this.onChoose, required this.onClose});
  final String scope, selected;
  final List<({String label, String value, String icon})> options;
  final void Function(String value) onChoose;
  final void Function() onClose;

  @override
  Widget build(BuildContext context) => Positioned(
        left: 52,
        top: 140,
        width: 384,
        child: FocusLayer(
          prefix: '$scope-account',
          portal: false,
          onBack: onClose,
          builder: (context, _) => Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.surface2, borderRadius: BorderRadius.circular(D.rPanel)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final (i, o) in options.indexed)
                Padding(
                  padding: EdgeInsets.only(top: i > 0 ? 4 : 0),
                  child: Focusable(
                    options: FocusOptions(
                      autofocus: i == 0,
                      label: o.label,
                      onSelect: () => onChoose(o.value),
                      onArrow: (d) {
                        if (d == Direction.left) onClose();
                        return d == Direction.left || d == Direction.right;
                      },
                    ),
                    builder: (context, focused) => ValueListenableBuilder(
                      valueListenable: accent,
                      builder: (_, a, _) {
                        final on = o.value == selected;
                        final fg = focused ? C.accentText : (on ? C.ink : C.ink2);
                        return Container(
                          height: 64,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          decoration: BoxDecoration(color: focused ? a : null, borderRadius: BorderRadius.circular(32)),
                          child: Row(children: [
                            Icon(o.icon, size: 32, color: fg),
                            const SizedBox(width: 22),
                            Expanded(child: Text(o.label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(T.body, weight: FontWeight.w600, color: fg))),
                            if (on) Tick(color: focused ? C.accentText : a),
                          ]),
                        );
                      },
                    ),
                  ),
                ),
            ]),
          ),
        ),
      );
}
