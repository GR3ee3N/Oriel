// Oriel's Text: Flutter's, with the extra fonts added to its fallbacks when
// the text has characters only they draw.


import 'package:flutter/widgets.dart' as w;
import 'package:flutter/widgets.dart' hide Text;

import '../fonts.dart';

/// Updates text that uses optional fonts when another slice is ready.
class TextFonts extends InheritedNotifier<ValueNotifier<List<String>>> {
  TextFonts({super.key, required super.child}) : super(notifier: extraFonts);

  static TextStyle? resolve(BuildContext context, String data, TextStyle? style) {
    if (!needTextFonts(data)) return style;
    final families = context.dependOnInheritedWidgetOfExactType<TextFonts>()?.notifier?.value ?? extraFonts.value;
    if (families.isEmpty) return style;
    final base = style ?? DefaultTextStyle.of(context).style;
    return base.copyWith(fontFamilyFallback: [...?base.fontFamilyFallback, ...families]);
  }
}

class Text extends StatelessWidget {
  const Text(this.data, {super.key, this.style, this.textAlign, this.softWrap, this.overflow, this.maxLines});
  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final bool? softWrap;
  final TextOverflow? overflow;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final resolved = TextFonts.resolve(context, data, style);
    return w.Text(data, style: resolved, textAlign: textAlign, softWrap: softWrap, overflow: overflow, maxLines: maxLines);
  }
}
