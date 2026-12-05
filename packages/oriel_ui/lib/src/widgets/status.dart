// The clock at the top right of browse and detail pages, and the Home
// button beside it on detail pages.

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../format.dart';
import '../i18n.dart';
import '../nav.dart';
import '../router.dart';
import '../theme.dart';
import 'controls.dart';
import 'text.dart';

// One minute-aligned clock shared by every mounted page.
final _now = ValueNotifier(DateTime.now());
Timer? _clock;
int _clockUsers = 0;

void _tick() {
  _now.value = DateTime.now();
  final ms = DateTime.now().millisecondsSinceEpoch;
  _clock = Timer(Duration(milliseconds: 60000 - ms % 60000 + 50), _tick);
}

class Clock extends StatefulWidget {
  const Clock({super.key});

  @override
  State<Clock> createState() => _ClockState();
}

class _ClockState extends State<Clock> {
  @override
  void initState() {
    super.initState();
    if (_clockUsers++ == 0) _tick();
  }

  @override
  void dispose() {
    if (--_clockUsers == 0) _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: _now,
        builder: (_, now, _) => SizedBox(
          height: 44,
          child: Center(child: OrielText(hhmm(now), style: inter(T.body, weight: w650, color: C.ink, features: tabular))),
        ),
      );
}

/// Home button beside the clock at the top right of detail pages. Down
/// returns to [down], the page's main button, rather than the nearest thing
/// below the corner.
class DetailHead extends StatelessWidget {
  const DetailHead({super.key, this.down, this.onHome});
  final FocusEntry? Function()? down;

  /// Hands the Home button's entry to the page.
  final void Function(FocusEntry e)? onHome;

  @override
  Widget build(BuildContext context) => Row(children: [
        Button(
          small: true,
          icon: 'home',
          label: t('action.home'),
          group: 'head',
          initial: false,
          onEntry: onHome,
          onSelect: goHome,
          onArrow: (d) {
            if (d != Direction.down) return false;
            final target = down?.call();
            if (target == null || !target.connected) return false;
            nav.focusOn(target);
            return true;
          },
        ),
        const SizedBox(width: 18),
        const Clock(),
      ]);
}
