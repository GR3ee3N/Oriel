// Choice list in a panel at the right, over a dimmed page.

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';

import '../data.dart';
import '../frame.dart';
import '../i18n.dart';
import '../nav.dart';
import '../session.dart';
import '../theme.dart';
import 'dialog.dart';
import 'icon.dart';
import 'text.dart';

class PanelOption<V> {
  const PanelOption({required this.label, required this.value, this.detail, this.current, this.icon, this.swatch});
  final String label;
  final V value;

  /// Second line, e.g. "Forced · foreign dialogue only".
  final String? detail;

  /// Current value of a sub-setting, shown at the right.
  final String? current;
  final String? icon;
  final Color? swatch;
}

/// Focus starts on the selected option, or on [focus] in a list without one;
/// Back calls [onClose]. The caller decides whether a choice closes the
/// panel, so one panel can step into a sub-list.
class Panel<V> extends StatefulWidget {
  const Panel({super.key, required this.title, this.hint, required this.options, this.selected, this.focus, required this.onChoose, required this.onClose, this.portal = true});
  final String title;
  final String? hint;
  final List<PanelOption<V>> options;
  final V? selected, focus;
  final void Function(V value) onChoose;
  final void Function() onClose;
  final bool portal;

  @override
  State<Panel<V>> createState() => _PanelState<V>();
}

class _PanelState<V> extends State<Panel<V>> {
  final _scroll = ScrollController();
  String? _scope;

  @override
  void didUpdateWidget(Panel<V> old) {
    super.didUpdateWidget(old);
    if (old.title != widget.title) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
      afterFrame(() {
        final s = _scope;
        if (mounted && s != null && nav.activeScope.value == s) nav.setScope(s, fresh: true);
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusLayer(
        prefix: 'panel',
        portal: widget.portal,
        onBack: widget.onClose,
        builder: (context, scope) {
          _scope = scope;
          return Stack(children: [
            Positioned.fill(
              child: ValueListenableBuilder(
                valueListenable: appSteady,
                builder: (_, s, _) => ColoredBox(color: s.mode == Mode.osd ? const Color(0x99000000) : const Color(0x9e0a0b10)),
              ),
            ),
            Positioned(
              right: D.safeX,
              top: 72,
              bottom: 72,
              width: 640,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 24),
                decoration: BoxDecoration(color: C.surface, borderRadius: BorderRadius.circular(D.rPanel)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: OrielText(widget.title, style: inter(T.heading, weight: w650, height: 1.15))),
                  if (widget.hint != null)
                    Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 0), child: OrielText(widget.hint!, style: inter(T.caption, color: C.ink3, height: 1.35))),
                  const SizedBox(height: 18),
                  Expanded(
                    child: ClipRect(
                      child: SingleChildScrollView(
                        controller: _scroll,
                        physics: const NeverScrollableScrollPhysics(),
                        child: Column(children: [for (final o in widget.options) _option(o)]),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          ]);
        },
      );

  Widget _option(PanelOption<V> o) {
    final isSelected = widget.selected != null && o.value == widget.selected;
    FocusEntry? entry;
    return Padding(
      key: ValueKey((widget.title, o.value)),
      padding: const EdgeInsets.only(bottom: 2),
      child: Focusable(
        onEntry: (e) => entry = e,
        options: FocusOptions(
          autofocus: o.value == (widget.selected ?? widget.focus),
          label: o.label,
          onFocus: () => afterFrame(() {
            final e = entry;
            if (e == null || !e.connected) return;
            Scrollable.ensureVisible(e.context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
            Scrollable.ensureVisible(e.context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
          }),
          onSelect: () => widget.onChoose(o.value),
        ),
        builder: (context, focused) {
          final a = AppTheme.of(context).accent;
          final fg = focused ? C.accentText : (isSelected ? C.ink : C.ink2);
          return Container(
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
            decoration: BoxDecoration(color: focused ? a : null, borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              if (o.icon != null) ...[OrielIcon(o.icon!, size: 28, color: fg), const SizedBox(width: 16)],
              if (o.swatch != null) ...[
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(color: o.swatch, shape: BoxShape.circle, border: Border.all(color: C.surface, width: 3, strokeAlign: BorderSide.strokeAlignOutside)),
                ),
                const SizedBox(width: 16),
              ],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  OrielText(o.label, style: inter(T.meta, color: fg, height: 1.35)),
                  if (o.detail != null) OrielText(o.detail!, style: inter(T.caption, color: focused ? C.accentText : C.ink3, height: 1.35)),
                ]),
              ),
              if (o.current != null) OrielText(o.current!, style: inter(T.meta, weight: FontWeight.w600, color: focused ? C.accentText : C.ink)),
              if (isSelected) Padding(padding: const EdgeInsets.only(left: 16), child: OrielIcon('check', size: 28, strokeWidth: 2.8, color: focused ? C.accentText : a)),
            ]),
          );
        },
      ),
    );
  }
}

/// Server choice for error states; the rail's profile menu offers the same list.
class ServerPicker extends StatelessWidget {
  const ServerPicker({super.key, required this.onClose});
  final void Function() onClose;

  @override
  Widget build(BuildContext context) => Panel<String>(
        title: t('settings.server'),
        options: [for (final o in session.serverOptions()) PanelOption(label: o.label, value: o.value, icon: 'server')],
        selected: session.serverId,
        onChoose: (id) {
          onClose();
          session.chooseServer(id);
        },
        onClose: onClose,
      );
}
