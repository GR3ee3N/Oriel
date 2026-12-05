// Parts every detail page shares, from Oriel's details.css: the info at
// the top left, rows below it that scroll up over it, and the dimming
// behind scrolled rows.

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import '../i18n.dart';
import '../theme.dart';
import '../widgets/controls.dart';
import '../widgets/dialog.dart';
import '../widgets/panel.dart';
import '../widgets/skeleton.dart';

// Rows start at y=770 under the info; scrolled rows move up to y=182.
const detailLead = 588.0;

/// The page's info, faded and moved up as far as the rows scroll, so it
/// stays above them: out of Down's path, and Up from the top row reaches it last.
class DetailInfo extends StatelessWidget {
  const DetailInfo({super.key, this.scroll, this.lead = detailLead, required this.child});
  final ValueListenable<double>? scroll;
  final double lead;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final s = scroll;
    if (s == null) return child;
    return ValueListenableBuilder<double>(
      valueListenable: s,
      child: child,
      builder: (_, y, child) {
        if (y <= 0) return child!;
        final o = lead > 0 ? (1 - y / lead).clamp(0.0, 1.0) : 0.0;
        return Transform.translate(
          offset: Offset(0, -y),
          child: Opacity(opacity: o, child: child),
        );
      },
    );
  }
}

/// Scrolled rows span the whole width, including the backdrop's bright
/// side, so the backdrop dims behind them.
class ScrollDim extends StatelessWidget {
  const ScrollDim({super.key, this.scroll, this.lead = detailLead, this.on = false});
  final ValueListenable<double>? scroll;
  final double lead;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final s = scroll;
    if (s != null) {
      return IgnorePointer(
        child: ValueListenableBuilder<double>(
          valueListenable: s,
          builder: (_, y, _) {
            final o = lead > 0 ? (y / lead).clamp(0.0, 1.0) : (y > 0 ? 1.0 : 0.0);
            return o <= 0 ? const SizedBox.shrink() : ColoredBox(color: Color.fromRGBO(11, 13, 18, 0.878 * o));
          },
        ),
      );
    }
    return IgnorePointer(
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: on ? 1 : 0),
        duration: AppTheme.of(context).move,
        curve: ease,
        builder: (_, o, _) => o <= 0 ? const SizedBox.shrink() : ColoredBox(color: Color.fromRGBO(11, 13, 18, 0.878 * o)),
      ),
    );
  }
}

/// A detail page's info and buttons while it loads; a show's adds season posters.
class DetailSkeleton extends StatelessWidget {
  const DetailSkeleton({super.key, this.show = false});
  final bool show;

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned(
          left: D.detailX,
          top: 104,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Block(width: 400, height: 100, top: 50),
            const Block(width: 420, height: 26, top: 30),
            const Block(width: 820, height: 22, top: 25),
            const Block(width: 820, height: 22, top: 14),
            if (!show) ...[const Block(width: 560, height: 22, top: 14), const Block(width: 360, height: 20, top: 25)],
            Padding(
              padding: EdgeInsets.only(top: show ? 41 : 37),
              child: Row(children: [
                Container(width: 280, height: 68, decoration: BoxDecoration(color: C.surface, borderRadius: BorderRadius.circular(34))),
                for (var i = 0; i < 2; i++)
                  Padding(
                    padding: const EdgeInsets.only(left: 18),
                    child: Container(width: 68, height: 68, decoration: const BoxDecoration(color: C.surface, shape: BoxShape.circle)),
                  ),
              ]),
            ),
          ]),
        ),
        if (show) const Positioned(left: 120, top: 622, child: SkeletonCards(count: 3, width: 220, height: 330)),
      ]);
}

/// The page's failure to load, with Try again.
class DetailFailed extends StatelessWidget {
  const DetailFailed({super.key, required this.retry});
  final void Function() retry;

  @override
  Widget build(BuildContext context) => Message(icon: 'warning', title: t('details.loadFailed'), children: [
        Button(icon: 'restart', label: t('action.retry'), autofocus: true, onSelect: retry),
      ]);
}

/// Buttons in a row, 18px apart.
Widget actionRow(List<Widget> buttons) => Row(spacing: 18, children: buttons);

class DetailMoreOption {
  const DetailMoreOption({required this.label, required this.icon, required this.onSelect});
  final String label;
  final String icon;
  final VoidCallback onSelect;
}

/// Unified More panel and Full description reader for Movie, Show, and Season screens.
class DetailMore extends StatefulWidget {
  const DetailMore({
    super.key,
    required this.title,
    this.descriptionTitle,
    this.description,
    this.options = const [],
    required this.onClose,
  });

  final String title;
  final String? descriptionTitle;
  final String? description;
  final List<DetailMoreOption> options;
  final VoidCallback onClose;

  @override
  State<DetailMore> createState() => _DetailMoreState();
}

class _DetailMoreState extends State<DetailMore> {
  late bool _reading = widget.options.isEmpty && _hasDescription;
  int? _focus;

  bool get _hasDescription => (widget.description ?? '').isNotEmpty;

  @override
  Widget build(BuildContext context) {
    if (_reading && _hasDescription) {
      return Reader(
        title: widget.descriptionTitle ?? widget.title,
        text: widget.description!,
        onClose: widget.options.isEmpty ? widget.onClose : () => setState(() => _reading = false),
      );
    }
    final items = <PanelOption<int>>[
      if (_hasDescription) PanelOption(label: t('action.description'), value: -1, icon: 'info'),
      for (final (i, o) in widget.options.indexed) PanelOption(label: o.label, value: i, icon: o.icon),
    ];
    return Panel<int>(
      title: widget.title,
      options: items,
      focus: _focus,
      onChoose: (choice) {
        _focus = choice;
        if (choice == -1) {
          setState(() => _reading = true);
          return;
        }
        widget.onClose();
        widget.options[choice].onSelect();
      },
      onClose: widget.onClose,
    );
  }
}
