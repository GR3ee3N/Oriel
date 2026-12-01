// Cast portraits, names and roles.
// Select lists their titles in this library.

import '../ui.dart';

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

class _PeopleState extends State<People> {
  int col = 0;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Text(widget.title, style: inter(T.heading, weight: w650, height: 1.2, color: widget.quietTitle ? C.ink2 : C.ink)),
        ),
        SizedBox(
          height: _size + 16 + T.caption * 1.35 * 2,
          width: double.infinity,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: -col * (_size + _gap)),
            duration: move,
            curve: ease,
            builder: (_, x, child) => Transform.translate(offset: Offset(x, 0), child: child),
            child: Stack(clipBehavior: Clip.none, children: [
              for (final (i, p) in widget.people.indexed)
                if (i >= col - 2 && i < col + 14)
                  Positioned(
                    key: ValueKey(i),
                    left: i * (_size + _gap),
                    top: 0,
                    width: _size,
                    child: Focusable(
                      options: FocusOptions(
                        group: widget.group,
                        initial: widget.initial,
                        entry: () => i == col,
                        label: p.name,
                        onFocus: () => setState(() => col = i),
                        onSelect: () => widget.onSelect(p),
                      ),
                      builder: (context, focused) => Column(children: [
                        AnimatedScale(
                          scale: focused ? zoom : 1,
                          duration: move,
                          curve: ease,
                          child: Ring(
                            on: focused,
                            radius: _size / 2,
                            child: ClipOval(
                              child: Container(
                                width: _size,
                                height: _size,
                                color: C.surface2,
                                alignment: Alignment.center,
                                child: NetImage(
                                  p.photo == null ? null : provider().image(p.photo!, _size.toInt(), _size.toInt()),
                                  fallback: Text(p.name.isEmpty ? '' : p.name[0], style: inter(56, weight: FontWeight.w700, color: C.ink3)),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, textAlign: TextAlign.center, style: inter(T.caption, weight: FontWeight.w600, height: 1.35, color: focused ? C.ink : C.ink2)),
                        Text(p.role ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, textAlign: TextAlign.center, style: inter(T.caption, height: 1.35, color: focused ? C.ink2 : C.ink3)),
                      ]),
                    ),
                  ),
            ]),
          ),
        ),
      ]);
}
