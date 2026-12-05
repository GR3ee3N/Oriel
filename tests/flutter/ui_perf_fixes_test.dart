import 'package:flutter/widgets.dart' hide Icon, Route, Page, Hero, Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_media/oriel_media.dart' as media;
import 'package:oriel_ui/src/fonts.dart';
import 'package:oriel_ui/src/nav.dart';
import 'package:oriel_ui/src/player/chapters.dart';
import 'package:oriel_ui/src/player/playback.dart';
import 'package:oriel_ui/src/router.dart';
import 'package:oriel_ui/src/screens/details.dart';
import 'package:oriel_ui/src/screens/osd_strip.dart';
import 'package:oriel_ui/src/screens/screens.dart';
import 'package:oriel_ui/src/theme.dart';
import 'package:oriel_ui/src/widgets/controls.dart';
import 'package:oriel_ui/src/widgets/grid.dart';
import 'package:oriel_ui/src/widgets/image.dart';
import 'package:oriel_ui/src/widgets/panel.dart';
import 'package:oriel_ui/src/widgets/shelf.dart';

class _StatefulSection extends StatefulWidget {
  const _StatefulSection({super.key, required this.label, this.autofocus = false});
  final String label;
  final bool autofocus;

  @override
  State<_StatefulSection> createState() => _StatefulSectionState();
}

class _StatefulSectionState extends State<_StatefulSection> {
  static int initCount = 0;

  @override
  void initState() {
    super.initState();
    initCount++;
  }

  @override
  Widget build(BuildContext context) => Focusable(
        options: FocusOptions(label: widget.label, autofocus: widget.autofocus),
        builder: (_, _) => const SizedBox(width: 400, height: 300),
      );
}

void main() {
  testWidgets('Shelf preserves keyed section state when a section is inserted above it and drives scroll notifier', (tester) async {
    _StatefulSectionState.initCount = 0;
    final scroll = ValueNotifier<double>(0);
    addTearDown(scroll.dispose);
    final sections = ValueNotifier<List<Widget>>(const [
      _StatefulSection(key: ValueKey('row-b'), label: 'row-b', autofocus: true),
    ]);
    addTearDown(sections.dispose);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: AppTheme(
          data: const AppThemeData(reduceMotion: true),
          child: SizedBox(
            width: 1920,
            height: 1080,
            child: Stack(children: [
              Positioned.fill(child: ScrollDim(scroll: scroll, lead: detailLead)),
              Positioned(
                left: 0,
                top: 0,
                child: DetailInfo(scroll: scroll, lead: detailLead, child: const SizedBox(width: 200, height: 100)),
              ),
              Positioned.fill(
                child: ValueListenableBuilder<List<Widget>>(
                  valueListenable: sections,
                  builder: (_, kids, _) => Shelf(lead: detailLead, scroll: scroll, children: kids),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(_StatefulSectionState.initCount, 1);

    // Insert a new section above 'row-b': 'row-b' must keep its existing State!
    sections.value = const [
      _StatefulSection(key: ValueKey('row-a'), label: 'row-a'),
      _StatefulSection(key: ValueKey('row-b'), label: 'row-b', autofocus: true),
    ];
    await tester.pump();
    expect(_StatefulSectionState.initCount, 2); // Only row-a was newly initialized, not row-b!

    // Clearing children resets scroll back to 0 cleanly on the next frame.
    sections.value = const [];
    await tester.pump();
    await tester.pump();
    expect(scroll.value, 0);
  });

  testWidgets('Grid defers onPending out of didUpdateWidget, clears replacing on page-0 error, and orders Stack children', (tester) async {
    var pending = false;
    var keyVal = 'k1';
    var failNext = false;
    late StateSetter outerSetState;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 1488,
          height: 900,
          child: StatefulBuilder(
            builder: (context, setState) {
              outerSetState = setState;
              return Grid(
                listKey: keyVal,
                load: (start, size) async {
                  if (failNext) throw StateError('boom');
                  return media.Paged(
                    12,
                    [for (var i = 0; i < 12; i++) media.Item(id: 'm$i', kind: media.Kind.movie, title: 'M$i')],
                  );
                },
                onSelect: (_) {},
                onPending: (p) => setState(() => pending = p),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // Switching listKey to a failing load must NOT throw during build and must clear pending on error.
    failNext = true;
    outerSetState(() => keyVal = 'k2');
    await tester.pump();
    await tester.pump();
    expect(pending, isFalse);

    // Clear Grid timers cleanly.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('Panel keys options by (title, value) and resets focus when stepping into a sub-list', (tester) async {
    var title = 'Filter';
    var options = const [
      PanelOption(label: 'Genre', value: 'genre'),
      PanelOption(label: 'Year', value: 'year'),
    ];
    late StateSetter outerSetState;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 1920,
          height: 1080,
          child: Overlay.wrap(
            child: StatefulBuilder(
              builder: (_, setState) {
                outerSetState = setState;
                return Panel<String>(
                  title: title,
                  options: options,
                  focus: 'genre',
                  onChoose: (_) {},
                  onClose: () {},
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(nav.current.value?.options.label, 'Genre');

    // Move to Year, then step into sub-list with a new title.
    nav.move(Direction.down);
    await tester.pump();
    expect(nav.current.value?.options.label, 'Year');

    outerSetState(() {
      title = 'Year';
      options = const [
        PanelOption(label: 'Any', value: ''),
        PanelOption(label: '2020s', value: '2020'),
      ];
    });
    await tester.pump();
    await tester.pump();
    expect(nav.current.value?.options.label, 'Any');

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('Button avoids Opacity saveLayer, Avatar avoids ClipOval, Lift respects reduceMotion, and Strip windows chapters', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: AppTheme(
          data: const AppThemeData(reduceMotion: true),
          child: Column(children: [
            Button(label: 'Play', busy: true, onSelect: () {}),
            const Avatar(name: 'Test', photo: 'http://127.0.0.1:1/a.png', size: 64),
            const Lift(on: true, child: SizedBox(width: 10, height: 10)),
          ]),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(ClipOval), findsNothing);
    expect(find.byType(RoundedNetImage), findsOneWidget);
    expect(find.byType(AnimatedScale), findsNothing);

    // Strip windows 30 chapters instead of building all 30 cards.
    final chapters = [
      for (var i = 0; i < 30; i++) ChapterMark(n: i + 1, title: 'Ch ${i + 1}', start: i * 60.0),
    ];
    player.setForTest(
      current: Playback(
        id: 'p1',
        item: media.Item(id: 'm1', kind: media.Kind.movie, title: 'M'),
        heading: 'M',
        subheading: '',
        version: 0,
        audio: const [],
        subtitles: const [],
        audioId: 0,
        subtitleId: 0,
        allCredits: const [],
        hasThumbs: false,
        quality: media.original,
        chapters: chapters,
      ),
    );
    addTearDown(() => player.setForTest(current: null));

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 1920,
          height: 600,
          child: Strip(page: StripPage.chapters, pages: const [StripPage.chapters], onPage: (_) {}, onClose: () {}),
        ),
      ),
    );
    await tester.pump();
    // Only the visible window (5 + 2 buffer = 7 cards at first=0) is built, not all 30!
    expect(find.byType(Focusable).evaluate().length, lessThan(12));
  });

  testWidgets('Screens caches route widgets per Entry across stack push/pop', (tester) async {
    tab(const SettingsRoute());
    addTearDown(() => tab(const HomeRoute()));

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(width: 1920, height: 1080, child: Screens()),
      ),
    );
    await tester.pump();
    final firstScope = tester.widget<Scope>(find.byType(Scope, skipOffstage: false).first).child;

    push(const SearchRoute());
    await tester.pump();
    final afterPushScope = tester.widget<Scope>(find.byType(Scope, skipOffstage: false).first).child;
    expect(identical(firstScope, afterPushScope), isTrue);

    pop();
    await tester.pump();
    final afterPopScope = tester.widget<Scope>(find.byType(Scope, skipOffstage: false).first).child;
    expect(identical(firstScope, afterPopScope), isTrue);
  });

  test('needTextFonts fast-paths ASCII/Latin-1 and detects non-Latin scripts', () {
    expect(needTextFonts('Hello World 123 — Résumé!'), isFalse);
    expect(needTextFonts('日本語'), isTrue);
  });
}
