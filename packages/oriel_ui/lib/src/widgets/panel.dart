// Choice list in a panel at the right, over a dimmed page.

import 'dart:math' show pi;

import '../ui.dart';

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

/// A tick at the right of a selected option.
class Tick extends StatelessWidget {
  const Tick({super.key, required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 16),
        // 4px borders at the right & bottom of a 12×22 box, turned 45°.
        child: Transform.translate(
          offset: const Offset(-6, -3),
          child: Transform.rotate(
            angle: pi / 4,
            child: Container(
              width: 16,
              height: 26,
              decoration: BoxDecoration(border: Border(right: BorderSide(color: color, width: 4), bottom: BorderSide(color: color, width: 4))),
            ),
          ),
        ),
      );
}

/// Focus starts on the selected option, or on [focus] in a list without one;
/// Back calls [onClose]. The caller decides whether a choice closes the
/// panel, so one panel can step into a sub-list.
class Panel<V> extends StatelessWidget {
  const Panel({super.key, required this.title, this.hint, required this.options, this.selected, this.focus, required this.onChoose, required this.onClose});
  final String title;
  final String? hint;
  final List<PanelOption<V>> options;
  final V? selected, focus;
  final void Function(V value) onChoose;
  final void Function() onClose;

  @override
  Widget build(BuildContext context) => FocusLayer(
        prefix: 'panel',
        onBack: onClose,
        builder: (context, scope) => Stack(children: [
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
                Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(title, style: inter(T.heading, weight: w650, height: 1.15))),
                if (hint != null)
                  Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 0), child: Text(hint!, style: inter(T.caption, color: C.ink3, height: 1.35))),
                const SizedBox(height: 18),
                Expanded(
                  child: ClipRect(
                    child: SingleChildScrollView(
                      physics: const NeverScrollableScrollPhysics(),
                      child: Column(children: [for (final o in options) _option(o)]),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ]),
      );

  Widget _option(PanelOption<V> o) {
    final isSelected = selected != null && o.value == selected;
    FocusEntry? entry;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Focusable(
        onEntry: (e) => entry = e,
        options: FocusOptions(
          autofocus: o.value == (selected ?? focus),
          label: o.label,
          onFocus: () => afterFrame(() {
            final e = entry;
            if (e == null || !e.connected) return;
            Scrollable.ensureVisible(e.context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
            Scrollable.ensureVisible(e.context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
          }),
          onSelect: () => onChoose(o.value),
        ),
        builder: (context, focused) {
          return ValueListenableBuilder(
            valueListenable: accent,
            builder: (_, a, _) {
              final fg = focused ? C.accentText : (isSelected ? C.ink : C.ink2);
              return Container(
                constraints: const BoxConstraints(minHeight: 64),
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
                decoration: BoxDecoration(color: focused ? a : null, borderRadius: BorderRadius.circular(12)),
                child: Row(children: [
                  if (o.icon != null) ...[Icon(o.icon!, size: 28, color: fg), const SizedBox(width: 16)],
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
                      Text(o.label, style: inter(T.meta, color: fg, height: 1.35)),
                      if (o.detail != null) Text(o.detail!, style: inter(T.caption, color: focused ? C.accentText : C.ink3, height: 1.35)),
                    ]),
                  ),
                  if (o.current != null) Text(o.current!, style: inter(T.meta, weight: FontWeight.w600, color: focused ? C.accentText : C.ink)),
                  if (isSelected) Tick(color: focused ? C.accentText : a),
                ]),
              );
            },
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
        options: [for (final o in serverOptions()) PanelOption(label: o.label, value: o.value, icon: 'server')],
        selected: session.serverId,
        onChoose: (id) {
          onClose();
          chooseServer(id);
        },
        onClose: onClose,
      );
}
