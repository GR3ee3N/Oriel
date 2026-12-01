// App settings. Display mode, HDR
// and audio passthrough are configured in Kodi. Focus on a category shows
// its settings; Right enters them and Left returns. A setting opens a panel
// of choices.

import '../ui.dart';
import 'library.dart';

class _Setting {
  _Setting.choice({required this.label, this.hint, required this.value, this.swatch, required List<PanelOption<Object>> Function() options, required Object Function() selected, required void Function(Object) onChoose})
      : options = options,
        selected = selected,
        onChoose = onChoose,
        onSelect = null;
  _Setting.action({required this.label, this.hint, String Function()? value, this.onSelect})
      : value = value ?? (() => ''),
        swatch = null,
        options = null,
        selected = null,
        onChoose = null;

  final String label;
  final String? hint;
  final String Function() value;
  final Color Function()? swatch;
  final List<PanelOption<Object>> Function()? options;
  final Object Function()? selected;
  final void Function(Object)? onChoose;
  final void Function()? onSelect;

  bool get isChoice => options != null;
}

_Setting _onOff(String label, String hint, bool Function() get, void Function(bool) set, [List<String>? names]) {
  final n = names ?? [t('settings.off'), t('settings.on')];
  return _Setting.choice(
    label: label,
    hint: hint.isEmpty ? null : hint,
    value: () => get() ? n[1] : n[0],
    options: () => [PanelOption(label: n[0], value: false), PanelOption(label: n[1], value: true)],
    selected: get,
    onChoose: (v) => set(v as bool),
  );
}

String _creditsLabel(CreditsMode m) => switch (m) {
      CreditsMode.off => t('settings.off'),
      CreditsMode.manual => t('settings.manually'),
      CreditsMode.auto => t('settings.automatically'),
    };

_Setting _quality(String label, String key, int Function() get) => _Setting.choice(
      label: label,
      hint: t('settings.qualityHint'),
      value: () => qualityOf(get()).label,
      options: () => [for (final q in qualities) PanelOption(label: q.label, value: q.kbps)],
      selected: get,
      onChoose: (kbps) => setPref(key, kbps),
    );

String _fontsStatus() {
  final f = appState.value.fonts;
  if (f == null) return '';
  return switch (f.status) {
    FontsStatus.downloading => t('settings.fontsDownloading', {'percent': f.size > 0 ? (100 * f.received / f.size).floor() : 0}),
    FontsStatus.missing => t('settings.fontsMissing'),
    FontsStatus.installed => t('settings.fontsInstalled'),
    FontsStatus.outdated => t('settings.fontsOutdated'),
    FontsStatus.failed => t('settings.fontsFailed'),
  };
}

class Settings extends StatefulWidget {
  const Settings({super.key});

  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  int category = 0;
  _Setting? open;
  bool leaving = false, removingFonts = false;
  final _categories = <int, FocusEntry>{};

  @override
  void initState() {
    super.initState();
    for (final l in <Listenable>[prefsVersion, spoilerVersion, appSteady]) {
      l.addListener(_changed);
    }
  }

  @override
  void dispose() {
    for (final l in <Listenable>[prefsVersion, spoilerVersion, appSteady]) {
      l.removeListener(_changed);
    }
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  List<({String label, List<_Setting> settings})> get categories {
    final fonts = appState.value.fonts;
    final user = session.user;
    return [
      (
        label: t('settings.playback'),
        settings: [
          _quality(t('settings.qualityLocal'), 'qualityLocal', () => prefs.qualityLocal),
          _quality(t('settings.qualityRemote'), 'qualityRemote', () => prefs.qualityRemote),
          _onOff(t('settings.skipIntros'), '', () => prefs.autoSkipIntro, (on) => setPref('autoSkipIntro', on), [t('settings.manually'), t('settings.automatically')]),
          _Setting.choice(
            label: t('settings.skipCredits'),
            value: () => _creditsLabel(prefs.skipCredits),
            options: () => [for (final m in CreditsMode.values) PanelOption(label: _creditsLabel(m), value: m.name)],
            selected: () => prefs.skipCredits.name,
            onChoose: (name) => setPref('skipCredits', name),
          ),
        ],
      ),
      (
        label: t('settings.appearance'),
        settings: [
          _Setting.choice(
            label: t('settings.accent'),
            value: () => accentOf(prefs.accent).label,
            swatch: () => accentOf(prefs.accent).color,
            options: () => [for (final a in accents) PanelOption(label: a.label, value: a.id, swatch: a.color)],
            selected: () => prefs.accent,
            onChoose: (id) => setPref('accent', id),
          ),
          _onOff(t('settings.spoilers'), t('settings.spoilersHint'), () => hidesUnwatched(user?.id), (on) {
            if (user != null) setHidesUnwatched(user.id, on);
          }),
          _onOff(t('settings.motion'), t('settings.motionHint'), () => prefs.reduceMotion, (on) => setPref('reduceMotion', on)),
          if (fonts != null)
            _Setting.action(
              label: t('settings.fonts'),
              hint: t('settings.fontsHint', {'size': (fonts.size / 1e6).round()}),
              value: _fontsStatus,
              onSelect: () {
                final status = appState.value.fonts?.status;
                if (status == FontsStatus.installed) {
                  setState(() => removingFonts = true);
                } else if (status != FontsStatus.downloading) {
                  bridge.send('fonts-install');
                }
              },
            ),
        ],
      ),
      (
        label: t('settings.account'),
        settings: [
          _Setting.action(label: t('settings.profile'), value: () => session.user?.name ?? '', onSelect: session.multiUser ? changeUser : null),
          if (session.servers.length > 1)
            _Setting.choice(
              label: t('settings.server'),
              value: () => session.serverName ?? '',
              options: () => [for (final o in serverOptions()) PanelOption<Object>(label: o.label, value: o.value)],
              selected: () => session.serverId ?? '',
              onChoose: (id) => chooseServer(id as String),
            ),
          if (session.multiUser) _onOff(t('settings.autoSignIn'), t('settings.autoSignInHint'), () => prefs.autoSignIn, (on) => setPref('autoSignIn', on)),
          _Setting.action(label: t('action.signOut'), onSelect: () => setState(() => leaving = true)),
        ],
      ),
      (
        label: t('settings.about'),
        settings: [
          _Setting.action(label: t('settings.version'), value: () => '$product $version'),
          _Setting.action(label: t('settings.server'), hint: session.serverAddress, value: () => session.serverName ?? ''),
          _onOff(t('settings.debugLog'), t('settings.debugLogHint'), () => prefs.debugLog, (on) => setPref('debugLog', on)),
        ],
      ),
    ];
  }

  void _select(_Setting s) {
    if (s.isChoice) {
      setState(() => open = s);
    } else {
      s.onSelect?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cats = categories;
    final current = cats[category.clamp(0, cats.length - 1)];
    final o = open;
    return Stack(children: [
      const Positioned.fill(child: ScreenBg()),
      PageHead(title: t('nav.settings')),
      Positioned(
        left: D.rootX,
        top: 200,
        width: 380,
        child: Column(children: [
          for (final (i, c) in cats.indexed)
            Padding(
              padding: EdgeInsets.only(top: i > 0 ? 6 : 0),
              child: Focusable(
                onEntry: (e) => _categories[i] = e,
                options: FocusOptions(group: 'categories', autofocus: i == 0, label: c.label, onFocus: () => setState(() => category = i)),
                builder: (context, focused) => ValueListenableBuilder(
                  valueListenable: accent,
                  builder: (_, a, _) => Container(
                    height: 64,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(
                      // The category whose settings show keeps a surface while focus is in the list.
                      color: focused ? a : (i == category ? C.surface2 : null),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(c.label, style: inter(T.body, weight: FontWeight.w600, color: focused ? C.accentText : (i == category ? C.ink : C.ink2))),
                  ),
                ),
              ),
            ),
        ]),
      ),
      Positioned(
        left: 632,
        top: 200,
        width: 1060,
        child: Column(key: ValueKey(category), children: [
          for (final (i, s) in current.settings.indexed) Padding(padding: EdgeInsets.only(top: i > 0 ? 6 : 0), child: _row(s, i == 0)),
        ]),
      ),
      const Status(),
      const Rail(),
      if (o != null)
        Panel<Object>(
          title: o.label,
          hint: o.hint,
          options: o.options!(),
          selected: o.selected!(),
          onChoose: (v) {
            setState(() => open = null);
            o.onChoose!(v);
          },
          onClose: () => setState(() => open = null),
        ),
      if (leaving)
        Dialog(
          title: t('action.signOut'),
          choices: [
            DialogChoice(t('action.cancel'), () => setState(() => leaving = false)),
            DialogChoice(t('action.signOut'), signOut),
          ],
          onCancel: () => setState(() => leaving = false),
        ),
      if (removingFonts)
        Dialog(
          title: t('fonts.removeTitle'),
          body: t('fonts.removeBody'),
          choices: [
            DialogChoice(t('action.cancel'), () => setState(() => removingFonts = false)),
            DialogChoice(t('action.remove'), () {
              setState(() => removingFonts = false);
              bridge.send('fonts-remove');
            }),
          ],
          onCancel: () => setState(() => removingFonts = false),
        ),
    ]);
  }

  // Left from any setting returns to its category, which can sit higher
  // than a long list's lower rows.
  Widget _row(_Setting s, bool first) => Focusable(
        options: FocusOptions(
          group: 'settings',
          entry: () => first,
          label: s.label,
          onSelect: () => _select(s),
          onArrow: (d) {
            final c = _categories[category];
            if (d != Direction.left || c == null) return false;
            nav.focusOn(c);
            return true;
          },
        ),
        builder: (context, focused) => ValueListenableBuilder(
          valueListenable: accent,
          builder: (_, a, _) {
            final fg = focused ? C.accentText : C.ink;
            final dim = focused ? C.accentText : C.ink3;
            final swatch = s.swatch?.call();
            return Container(
              constraints: const BoxConstraints(minHeight: 84),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              decoration: BoxDecoration(color: focused ? a : null, borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(s.label, style: inter(T.body, color: fg)),
                    if (s.hint != null && s.hint!.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(s.hint!, style: inter(T.caption, color: dim))),
                  ]),
                ),
                const SizedBox(width: 40),
                if (swatch != null) ...[
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: swatch,
                      shape: BoxShape.circle,
                      boxShadow: [BoxShadow(color: focused ? C.accentText : const Color(0x1fffffff), spreadRadius: 3)],
                    ),
                  ),
                  const SizedBox(width: 14),
                ],
                Text(s.value(), maxLines: 1, softWrap: false, style: inter(T.body, weight: FontWeight.w500, color: focused ? C.accentText : C.ink2)),
              ]),
            );
          },
        ),
      );
}
