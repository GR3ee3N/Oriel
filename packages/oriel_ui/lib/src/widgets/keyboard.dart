// The on-screen keyboard of the address and password screens, laid out like
// Search's (search.css): fields above a grid of keys six wide.

import 'package:flutter/widgets.dart';

import '../nav.dart';
import '../theme.dart';
import 'icon.dart';
import 'text.dart';

const keyboardWidth = 520.0;
const _fieldHeight = 72.0;
const _gap = 10.0;
const _unit = (keyboardWidth - 5 * _gap) / 6;

/// One key; a wide key spans two columns and names an action.
class KeyCap {
  const KeyCap(this.label, this.onSelect, {this.wide = false, this.on = false, this.autofocus = false, this.onEntry});
  final String label;
  final void Function() onSelect;
  final bool wide, on, autofocus;
  final void Function(FocusEntry e)? onEntry;
}

/// Keys in rows of six; [exact] shows letters as they type, capitals
/// included, rather than in capitals.
class KeyGrid extends StatelessWidget {
  const KeyGrid({super.key, required this.keys, this.exact = false});
  final List<KeyCap> keys;
  final bool exact;

  @override
  Widget build(BuildContext context) => Wrap(spacing: _gap, runSpacing: _gap, children: [
        for (final k in keys)
          Focusable(
            onEntry: k.onEntry,
            options: FocusOptions(group: 'keyboard', area: 'keyboard', autofocus: k.autofocus, label: k.label, onSelect: k.onSelect),
            builder: (context, focused) {
              final a = AppTheme.of(context).accent;
              return Container(
                width: k.wide ? _unit * 2 + _gap : _unit,
                height: 64,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: focused ? a : C.surface, borderRadius: BorderRadius.circular(12)),
                child: OrielText(
                  k.wide || exact ? k.label : k.label.toUpperCase(),
                  style: inter(k.wide ? T.caption : T.body, weight: FontWeight.w600, color: focused ? C.accentText : (k.on ? a : C.ink2)),
                ),
              );
            },
          ),
      ]);
}

/// The hint beside the keyboard lines up with its field.
class KeyHint extends StatelessWidget {
  const KeyHint(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: _fieldHeight),
        child: Align(alignment: Alignment.centerLeft, heightFactor: 1, child: OrielText(text, style: inter(T.body, color: C.ink2, height: 1.35))),
      );
}

/// A text field above the keys: an icon, the text or a placeholder, and a
/// caret while it takes the keys. With [onSelect] it takes focus, so a
/// screen with several fields can switch between them.
class KeyField extends StatelessWidget {
  const KeyField({super.key, required this.icon, required this.text, required this.placeholder, this.active = true, this.onSelect});
  final String icon, text, placeholder;
  final bool active;
  final void Function()? onSelect;

  Widget _box(BuildContext context, bool focused) {
    final a = AppTheme.of(context).accent;
    return Container(
      height: _fieldHeight,
      padding: const EdgeInsets.symmetric(horizontal: 22),
      decoration: BoxDecoration(
        color: C.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(width: 4, color: focused ? a : const Color(0x00000000)),
      ),
      child: Row(children: [
        OrielIcon(icon, color: C.ink3),
        const SizedBox(width: 14),
        if (text.isEmpty)
          OrielText(placeholder, style: inter(T.body, weight: FontWeight.w500, color: C.ink3))
        else
          // Text wider than the field loses its start, keeping the newest characters beside the caret.
          Flexible(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              physics: const NeverScrollableScrollPhysics(),
              child: OrielText(text, maxLines: 1, softWrap: false, style: inter(T.body, weight: FontWeight.w600)),
            ),
          ),
        const SizedBox(width: 14),
        if (active) Transform.translate(offset: const Offset(-10, 0), child: Container(width: 3, height: 34, color: a)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final select = onSelect;
    if (select == null) return _box(context, false);
    return Focusable(
      options: FocusOptions(group: 'fields', area: 'keyboard', label: placeholder, onFocus: select, onSelect: select),
      builder: (context, focused) => _box(context, focused),
    );
  }
}
