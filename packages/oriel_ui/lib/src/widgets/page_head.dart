import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'text.dart';

/// The page's title at the top left, as on library and list pages.
class PageHead extends StatelessWidget {
  const PageHead({super.key, required this.title, this.note});
  final String title;
  final String? note;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        OrielText(title, style: inter(T.title, weight: FontWeight.w700, height: 1.15)),
        if (note != null) ...[const SizedBox(width: 24), OrielText(note!, style: inter(T.meta, color: C.ink3))],
      ]);
}
