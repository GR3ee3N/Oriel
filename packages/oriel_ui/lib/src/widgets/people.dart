// Cast portraits, names and roles.
// Select lists their titles in this library.

import 'package:flutter/widgets.dart';
import 'package:oriel_media/oriel_media.dart';

import '../nav.dart';
import '../session.dart';
import '../theme.dart';
import 'image.dart';
import 'slide.dart';
import 'text.dart';
import 'tile.dart';

const _size = 150.0, _gap = 36.0;

class People extends StatefulWidget {
  const People({super.key, required this.title, required this.people, required this.group, this.initial = true, this.quietTitle = false, required this.onSelect});

  /// The heading in the secondary colour, while the row waits below other content.
  final bool quietTitle;
  final String title;
  final List<Person> people;
  final String group;
  final bool initial;
  final void Function(Person p) onSelect;

  @override
  State<People> createState() => _PeopleState();
}

class _PeopleState extends State<People> with SingleTickerProviderStateMixin {
  int col = 0;
  AppThemeData _theme = AppTheme.fallback;
  late final _slide = SlideOffset(this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _theme = AppTheme.of(context);
  }

  @override
  void didUpdateWidget(People old) {
    super.didUpdateWidget(old);
    final next = widget.people.isEmpty ? 0 : col.clamp(0, widget.people.length - 1);
    if (next != col) {
      col = next;
      _slide.animateTo(-col * (_size + _gap), _theme.move);
    }
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  void _focus(int i) {
    if (col == i) return;
    setState(() => col = i);
    _slide.animateTo(-col * (_size + _gap), _theme.move);
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: OrielText(widget.title, style: inter(T.heading, weight: w650, height: 1.2, color: widget.quietTitle ? C.ink2 : C.ink)),
        ),
        SizedBox(
          height: _size + 16 + T.caption * 1.35 * 2,
          width: double.infinity,
          child: ValueListenableBuilder<double>(
            valueListenable: _slide.notifier,
            builder: (_, x, child) => Transform.translate(offset: Offset(x, 0), child: child),
            child: Stack(clipBehavior: Clip.none, children: [
              for (final (i, p) in widget.people.indexed)
                if (i >= col - 2 && i < col + 10)
                  Positioned(
                    key: ValueKey(i),
                    left: i * (_size + _gap),
                    top: 0,
                    width: _size,
                    child: RepaintBoundary(
                      child: _PersonCard(
                        person: p,
                        group: widget.group,
                        initial: widget.initial,
                        entry: () => i == col,
                        onFocus: () => _focus(i),
                        onSelect: () => widget.onSelect(p),
                      ),
                    ),
                  ),
            ]),
          ),
        ),
      ]);
}

class _PersonCard extends StatelessWidget {
  const _PersonCard({required this.person, required this.group, required this.initial, required this.entry, required this.onFocus, required this.onSelect});
  final Person person;
  final String group;
  final bool initial;
  final bool Function() entry;
  final void Function() onFocus, onSelect;

  @override
  Widget build(BuildContext context) {
    final portrait = DecoratedBox(
      decoration: const BoxDecoration(color: C.surface2, shape: BoxShape.circle),
      child: SizedBox(
        width: _size,
        height: _size,
        child: Center(
          child: RoundedNetImage(
            person.photo == null ? null : session.provider.image(person.photo!, _size.toInt(), _size.toInt()),
            radius: _size / 2,
            fallback: Center(child: OrielText(person.name.characters.firstOrNull ?? '', style: inter(56, weight: FontWeight.w700, color: C.ink3))),
          ),
        ),
      ),
    );
    return Focusable(
      options: FocusOptions(
        group: group,
        initial: initial,
        entry: entry,
        label: person.name,
        onFocus: onFocus,
        onSelect: onSelect,
      ),
      builder: (context, focused) {
        final theme = AppTheme.of(context);
        return Column(children: [
          AnimatedScale(
            scale: focused ? theme.zoom : 1,
            duration: theme.move,
            curve: ease,
            child: Ring(on: focused, radius: _size / 2, child: portrait),
          ),
          const SizedBox(height: 16),
          OrielText(person.name, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, textAlign: TextAlign.center, style: inter(T.caption, weight: FontWeight.w600, height: 1.35, color: focused ? C.ink : C.ink2)),
          OrielText(person.role ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, textAlign: TextAlign.center, style: inter(T.caption, height: 1.35, color: focused ? C.ink2 : C.ink3)),
        ]);
      },
    );
  }
}
