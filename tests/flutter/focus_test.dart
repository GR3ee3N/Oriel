import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_media/oriel_media.dart' show Item, Kind, Paged;
import 'package:oriel_ui/src/nav.dart';
import 'package:oriel_ui/src/router.dart';
import 'package:oriel_ui/src/widgets/dialog.dart';
import 'package:oriel_ui/src/widgets/grid.dart';
import 'package:oriel_ui/src/widgets/row.dart';
import 'package:oriel_ui/src/widgets/tile.dart';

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

  test('goHome returns to the existing Home entry in one stack update', () {
    tab(const HomeRoute());
    final home = root();
    push(const ShowRoute('s1'));
    push(const SeasonRoute('s1', 'se1'));
    push(const MovieRoute('m1'));
    expect(stack.value.length, 4);

    var updates = 0;
    void onStack() => updates++;
    stack.addListener(onStack);
    addTearDown(() {
      stack.removeListener(onStack);
      tab(const HomeRoute());
    });

    goHome();
    expect(updates, 1);
    expect(stack.value, [same(home)]);
  });

  testWidgets('TileRow runs the latest onArrow callback without rebuilding cached tiles', (tester) async {
    final items = [Item(id: '1', kind: Kind.movie, title: 'One')];
    final hits = <String>[];
    Widget buildRow(String tag) => Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 1920,
            height: 600,
            child: TileRow(
              items: items,
              group: 'row',
              autofocus: true,
              onArrow: (_) {
                hits.add(tag);
                return true;
              },
              onSelect: (_) {},
            ),
          ),
        );

    await tester.pumpWidget(buildRow('first'));
    await tester.pump();
    expect(nav.move(Direction.up), isTrue);
    expect(hits, ['first']);

    await tester.pumpWidget(buildRow('second'));
    await tester.pump();
    expect(nav.move(Direction.up), isTrue);
    expect(hits, ['first', 'second']);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('Grid updates tile dimming when a tear-off predicate result changes', (tester) async {
    final items = [Item(id: '1', kind: Kind.movie, title: 'One')];
    var dimmed = false;
    bool isDim(Item _) => dimmed;
    Widget buildGrid() => Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 1488,
            height: 800,
            child: Grid(
              listKey: 'k',
              load: (_, _) => Future.value(Paged(1, items)),
              onSelect: (_) {},
              dim: isDim,
            ),
          ),
        );

    await tester.pumpWidget(buildGrid());
    await tester.pump();
    await tester.pump();
    expect(tester.widget<Tile>(find.byType(Tile)).dim, isFalse);

    dimmed = true;
    await tester.pumpWidget(buildGrid());
    await tester.pump();
    expect(tester.widget<Tile>(find.byType(Tile)).dim, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 350));
  });
}
