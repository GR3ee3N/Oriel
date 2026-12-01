import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_ui/src/nav.dart';
import 'package:oriel_ui/src/widgets/dialog.dart';

Widget target(String label) => Focusable(
  options: FocusOptions(label: label),
  builder: (_, _) => const SizedBox(width: 20, height: 20),
);

void main() {
  testWidgets('Back restores the chosen tile when nested panels close out of order', (tester) async {
    final open = ValueNotifier(<String>[]);
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: ValueListenableBuilder(
        valueListenable: open,
        builder: (_, layers, _) => Stack(children: [
          Row(children: [target('first'), target('second')]),
          for (final name in layers)
            FocusLayer(
              key: ValueKey(name),
              prefix: name,
              portal: false,
              onBack: () => open.value = open.value.where((n) => n != name).toList(),
              builder: (_, _) => target(name),
            ),
        ]),
      ),
    ));
    await tester.pump();
    expect(nav.move(Direction.right), isTrue);
    expect(nav.current.value?.options.label, 'second');
    open.value = ['options', 'choices'];
    await tester.pump();
    expect(nav.current.value?.options.label, 'choices');
    open.value = ['choices'];
    await tester.pump();
    expect(nav.current.value?.options.label, 'choices');
    expect(nav.back(), isTrue);
    await tester.pump();
    expect(nav.current.value?.options.label, 'second');
    expect(nav.back(), isFalse);
  });

  testWidgets('a mounted control follows its inherited scope', (tester) async {
    Widget page(String name) => Scope(name: name, child: target('button'));
    await tester.pumpWidget(page('main'));
    await tester.pump();
    final original = nav.current.value!;
    await tester.pumpWidget(page('details'));
    expect(nav.current.value, isNull);
    nav.focusOn(original);
    expect(nav.current.value, isNull);
    nav.setScope('details');
    expect(nav.current.value?.options.label, 'button');
    nav.setScope('main');
  });
}
