// Parts every detail page shares, from Oriel's details.css: the info at
// the top left, rows below it that scroll up over it, and the dimming
// behind scrolled rows.

import '../ui.dart';

// Rows start at y=770 under the info; scrolled rows move up to y=182.
const detailLead = 588.0;

/// The page's info, faded and moved up as far as the rows scroll, so it
/// stays above them: out of Down's path, and Up from the top row reaches it last.
class DetailInfo extends StatelessWidget {
  const DetailInfo({super.key, required this.scroll, required this.child, this.top = 104});
  final double scroll, top;
  final Widget child;

  @override
  Widget build(BuildContext context) => Positioned(
        left: D.detailX,
        top: top,
        width: 1400,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: scroll),
          duration: move,
          curve: ease,
          builder: (_, y, child) => Transform.translate(
            offset: Offset(0, -y),
            child: AnimatedOpacity(opacity: scroll > 0 ? 0 : 1, duration: move, curve: ease, child: child),
          ),
          child: child,
        ),
      );
}

/// Scrolled rows span the whole width, including the backdrop's bright
/// side, so the backdrop dims behind them.
class ScrollDim extends StatelessWidget {
  const ScrollDim({super.key, required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) => Positioned.fill(
        child: IgnorePointer(
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: on ? 1 : 0),
            duration: move,
            curve: ease,
            builder: (_, o, _) => o <= 0 ? const SizedBox.shrink() : ColoredBox(color: Color.fromRGBO(11, 13, 18, 0.878 * o)),
          ),
        ),
      );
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
  Widget build(BuildContext context) => Positioned(
        left: D.detailX,
        top: 300,
        child: Message(icon: 'warning', title: t('details.loadFailed'), children: [
          Button(icon: 'restart', label: t('action.retry'), autofocus: true, onSelect: retry),
        ]),
      );
}

/// Buttons in a row, 18px apart.
Widget actionRow(List<Widget> buttons) => Row(children: [
      for (final (i, b) in buttons.indexed) Padding(padding: EdgeInsets.only(left: i > 0 ? 18 : 0), child: b),
    ]);
