// A short list of choices at the right.
// The player's quality choice uses it.

import '../ui.dart';

class MenuOption<V> {
  const MenuOption({required this.label, required this.value, this.swatch});
  final String label;
  final V value;

  /// A colour swatch before the label.
  final Color? swatch;
}

/// Focus starts on the selected option; a choice or Back closes the menu.
class Menu<V> extends StatelessWidget {
  const Menu({super.key, required this.title, required this.options, this.selected, required this.onChoose, required this.onClose});
  final String title;
  final List<MenuOption<V>> options;
  final V? selected;
  final void Function(V value) onChoose;
  final void Function() onClose;

  @override
  Widget build(BuildContext context) => FocusLayer(
        prefix: 'menu',
        onBack: onClose,
        builder: (context, scope) => Stack(children: [
          const Positioned.fill(child: ColoredBox(color: Color(0x99000000))),
          Positioned(
            right: D.edge,
            top: 140,
            width: 640,
            child: Container(
              constraints: const BoxConstraints(maxHeight: 1080 - 140 - D.edge),
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(color: C.bgRaise, borderRadius: BorderRadius.circular(16)),
              child: ClipRect(
                child: SingleChildScrollView(
                  physics: const NeverScrollableScrollPhysics(),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Padding(padding: const EdgeInsets.only(bottom: 16), child: Text(title, style: inter(T.heading, weight: FontWeight.w700, height: 1.2))),
                    for (final o in options) _option(o),
                  ]),
                ),
              ),
            ),
          ),
        ]),
      );

  Widget _option(MenuOption<V> o) {
    final isSelected = o.value == selected;
    FocusEntry? entry;
    return Focusable(
      onEntry: (e) => entry = e,
      options: FocusOptions(
        autofocus: isSelected,
        label: o.label,
        onFocus: () => afterFrame(() {
          final e = entry;
          if (e == null || !e.connected) return;
          Scrollable.ensureVisible(e.context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
          Scrollable.ensureVisible(e.context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
        }),
        onSelect: () {
          onChoose(o.value);
          onClose();
        },
      ),
      builder: (context, focused) {
        return ValueListenableBuilder(
          valueListenable: accent,
          builder: (_, a, _) {
            final fg = focused ? C.accentText : C.text2;
            return Container(
              constraints: const BoxConstraints(minHeight: 60),
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 20),
              decoration: BoxDecoration(color: focused ? a : null, borderRadius: BorderRadius.circular(8)),
              child: Row(children: [
                if (o.swatch != null)
                  Container(
                    width: 30,
                    height: 30,
                    margin: const EdgeInsets.only(right: 18),
                    decoration: BoxDecoration(color: o.swatch, shape: BoxShape.circle, boxShadow: const [BoxShadow(color: C.bgRaise, spreadRadius: 3)]),
                  ),
                Expanded(child: Text(o.label, style: inter(T.body, color: fg, height: 1.25))),
                if (isSelected) Text('✓', style: inter(T.body, color: focused ? C.accentText : a, height: 1.25)),
              ]),
            );
          },
        );
      },
    );
  }
}
