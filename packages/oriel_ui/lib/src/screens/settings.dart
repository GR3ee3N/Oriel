// App settings. Display mode, HDR
// and audio passthrough are configured in Kodi. Focus on a category shows
// its settings; Right enters them and Left returns. A setting opens a panel
// of choices.

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../config.dart';
import '../data.dart';
import '../i18n.dart';
import '../nav.dart';
import '../prefs.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/backdrop.dart';
import '../widgets/dialog.dart';
import '../widgets/page_head.dart';
import '../widgets/panel.dart';
import '../widgets/rail.dart';
import '../widgets/status.dart';
import '../widgets/text.dart';

sealed class _Setting {
  const _Setting({required this.label, this.hint});
  final String label;
  final String? hint;
  String get displayValue;
  Color? get displaySwatch => null;
}

class _ChoiceSetting<V extends Object> extends _Setting {
  const _ChoiceSetting({
    required super.label,
    super.hint,
    required this.value,
    this.swatch,
    required this.options,
    required this.selected,
    required this.onChoose,
  });

  final String Function() value;
  final Color Function()? swatch;
  final List<PanelOption<V>> Function() options;
  final V Function() selected;
  final void Function(V) onChoose;

  @override
  String get displayValue => value();

  @override
  Color? get displaySwatch => swatch?.call();

  Widget buildPanel(VoidCallback onClose) => Panel<V>(
        title: label,
        hint: hint,
        options: options(),
        selected: selected(),
        onChoose: (v) {
          onClose();
          onChoose(v);
        },
        onClose: onClose,
      );
}

class _ActionSetting extends _Setting {
  const _ActionSetting({required super.label, super.hint, this.value, this.onSelect});

  final String Function()? value;
  final VoidCallback? onSelect;

  @override
  String get displayValue => value?.call() ?? '';
}

_ChoiceSetting<bool> _onOff(String label, String hint, bool Function() get, void Function(bool) set, [List<String>? names]) {
  final n = names ?? [t('settings.off'), t('settings.on')];
  return _ChoiceSetting<bool>(
    label: label,
    hint: hint.isEmpty ? null : hint,
    value: () => get() ? n[1] : n[0],
    options: () => [PanelOption(label: n[0], value: false), PanelOption(label: n[1], value: true)],
    selected: get,
    onChoose: set,
  );
}

String _creditsLabel(CreditsMode m) => switch (m) {
      CreditsMode.off => t('settings.off'),
      CreditsMode.manual => t('settings.manually'),
      CreditsMode.auto => t('settings.automatically'),
    };

String _upNextLabel(UpNextWhen w) => switch (w) {
      UpNextWhen.finalCredits => t('settings.upNextFinalCredits'),
      UpNextWhen.whenFinished => t('settings.upNextWhenFinished'),
    };

String _countdownLabel(int seconds) => seconds == 0 ? t('settings.immediate') : t('settings.seconds', {'n': seconds});

_ChoiceSetting<int> _quality(String label, int Function() get, void Function(int) set) => _ChoiceSetting<int>(
      label: label,
      hint: t('settings.qualityHint'),
      value: () => qualityOf(get()).label,
      options: () => [for (final q in qualities) PanelOption(label: q.label, value: q.kbps)],
      selected: get,
      onChoose: set,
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
  _ChoiceSetting<Object>? open;
  bool leaving = false, removingFonts = false;
  final _categories = <int, FocusEntry>{};

  @override
  void initState() {
    super.initState();
    for (final l in <Listenable>[prefs, prefs.spoilerVersion, appSteady]) {
      l.addListener(_changed);
    }
  }

  @override
  void dispose() {
    for (final l in <Listenable>[prefs, prefs.spoilerVersion, appSteady]) {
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
          _quality(t('settings.qualityLocal'), () => prefs.qualityLocal, prefs.setQualityLocal),
          _quality(t('settings.qualityRemote'), () => prefs.qualityRemote, prefs.setQualityRemote),
          _onOff(t('settings.skipIntros'), '', () => prefs.autoSkipIntro, prefs.setAutoSkipIntro, [t('settings.manually'), t('settings.automatically')]),
          _ChoiceSetting<CreditsMode>(
            label: t('settings.skipCredits'),
            hint: prefs.upNextWhen == UpNextWhen.finalCredits ? t('settings.skipCreditsHint') : null,
            value: () => _creditsLabel(prefs.skipCredits),
            options: () => [for (final m in CreditsMode.values) PanelOption(label: _creditsLabel(m), value: m)],
            selected: () => prefs.skipCredits,
            onChoose: prefs.setSkipCredits,
          ),
          _ChoiceSetting<UpNextWhen>(
            label: t('settings.upNextWhen'),
            value: () => _upNextLabel(prefs.upNextWhen),
            options: () => [
              PanelOption(
                label: _upNextLabel(UpNextWhen.finalCredits),
                value: UpNextWhen.finalCredits,
                detail: prefs.autoPlayCountdown == 0 ? t('settings.creditsDelay', {'delay': _countdownLabel(finalCreditsCountdown)}) : null,
              ),
              PanelOption(label: _upNextLabel(UpNextWhen.whenFinished), value: UpNextWhen.whenFinished),
            ],
            selected: () => prefs.upNextWhen,
            onChoose: prefs.setUpNextWhen,
          ),
          _onOff(
            t('settings.autoPlay'),
            '',
            () => prefs.autoPlay,
            prefs.setAutoPlay,
          ),
          if (prefs.autoPlay)
            _ChoiceSetting<int>(
              label: t('settings.autoPlayCountdown'),
              value: () => _countdownLabel(prefs.autoPlayCountdown),
              options: () => [
                for (final s in autoPlayCountdowns)
                  PanelOption(
                    label: _countdownLabel(s),
                    value: s,
                    detail: s == 0 && prefs.upNextWhen == UpNextWhen.finalCredits
                        ? t('settings.immediateTiming', {'when': _upNextLabel(UpNextWhen.whenFinished)})
                        : null,
                  ),
              ],
              selected: () => prefs.autoPlayCountdown,
              onChoose: prefs.setAutoPlayCountdown,
            ),
        ],
      ),
      (
        label: t('settings.appearance'),
        settings: [
          _ChoiceSetting<String>(
            label: t('settings.accent'),
            value: () => accentOf(prefs.accent).label,
            swatch: () => accentOf(prefs.accent).color,
            options: () => [for (final a in accents) PanelOption(label: a.label, value: a.id, swatch: a.color)],
            selected: () => prefs.accent,
            onChoose: prefs.setAccent,
          ),
          _onOff(t('settings.spoilers'), t('settings.spoilersHint'), () => prefs.hidesUnwatched(user?.id), (on) {
            if (user != null) prefs.setHidesUnwatched(user.id, on);
          }),
          _onOff(t('settings.motion'), t('settings.motionHint'), () => prefs.reduceMotion, prefs.setReduceMotion),
          if (fonts != null)
            _ActionSetting(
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
          _ActionSetting(label: t('settings.profile'), value: () => session.user?.name ?? '', onSelect: session.multiUser ? session.changeUser : null),
          if (session.servers.length > 1)
            _ChoiceSetting<String>(
              label: t('settings.server'),
              value: () => session.serverName ?? '',
              options: () => [for (final o in session.serverOptions()) PanelOption<String>(label: o.label, value: o.value)],
              selected: () => session.serverId ?? '',
              onChoose: session.chooseServer,
            ),
          if (session.multiUser) _onOff(t('settings.autoSignIn'), t('settings.autoSignInHint'), () => prefs.autoSignIn, prefs.setAutoSignIn),
          _ActionSetting(label: t('action.signOut'), onSelect: () => setState(() => leaving = true)),
        ],
      ),
      (
        label: t('settings.about'),
        settings: [
          _ActionSetting(label: t('settings.version'), value: () => '${appConfig.product} ${appConfig.version}'.trim()),
          _ActionSetting(label: t('settings.server'), hint: session.serverAddress, value: () => session.serverName ?? ''),
          _onOff(t('settings.debugLog'), '', () => prefs.debugLog, prefs.setDebugLog),
        ],
      ),
    ];
  }

  void _select(_Setting s) {
    switch (s) {
      case _ChoiceSetting<Object>():
        setState(() => open = s);
      case _ActionSetting(:final onSelect):
        onSelect?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cats = categories;
    final current = cats[category.clamp(0, cats.length - 1)];
    final o = open;
    return Stack(children: [
      const Positioned.fill(child: ScreenBg()),
      Positioned(left: D.rootX, top: 72, child: PageHead(title: t('nav.settings'))),
      Positioned(
        left: D.rootX,
        top: 200,
        width: 380,
        child: Column(spacing: 6, children: [
          for (final (i, c) in cats.indexed)
            Focusable(
              onEntry: (e) => _categories[i] = e,
              options: FocusOptions(group: 'categories', autofocus: i == 0, label: c.label, onFocus: () => setState(() => category = i)),
              builder: (context, focused) {
                final a = AppTheme.of(context).accent;
                return Container(
                  height: 64,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  alignment: Alignment.centerLeft,
                  decoration: BoxDecoration(
                    // The category whose settings show keeps a surface while focus is in the list.
                    color: focused ? a : (i == category ? C.surface2 : null),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: OrielText(c.label, style: inter(T.body, weight: FontWeight.w600, color: focused ? C.accentText : (i == category ? C.ink : C.ink2))),
                );
              },
            ),
        ]),
      ),
      Positioned(
        left: 632,
        top: 200,
        width: 1060,
        child: Column(key: ValueKey(category), spacing: 6, children: [
          for (final (i, s) in current.settings.indexed) _row(s, i == 0),
        ]),
      ),
      const Positioned(right: D.safeX, top: 64, child: Clock()),
      const Positioned.fill(child: Rail()),
      if (o != null) o.buildPanel(() => setState(() => open = null)),
      if (leaving)
        OrielDialog(
          title: t('settings.signOutTitle'),
          choices: [
            DialogChoice(t('action.cancel'), () => setState(() => leaving = false)),
            DialogChoice(t('action.signOut'), session.signOut),
          ],
          onCancel: () => setState(() => leaving = false),
        ),
      if (removingFonts)
        OrielDialog(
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
        builder: (context, focused) {
          final a = AppTheme.of(context).accent;
          final fg = focused ? C.accentText : C.ink;
          final dim = focused ? C.accentText : C.ink3;
          final swatch = s.displaySwatch;
          return Container(
            constraints: const BoxConstraints(minHeight: 84),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            decoration: BoxDecoration(color: focused ? a : null, borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  OrielText(s.label, style: inter(T.body, color: fg)),
                  if (s.hint != null && s.hint!.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: OrielText(s.hint!, style: inter(T.caption, color: dim))),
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
              OrielText(s.displayValue, maxLines: 1, softWrap: false, style: inter(T.body, weight: FontWeight.w500, color: focused ? C.accentText : C.ink2)),
            ]),
          );
        },
      );
}
