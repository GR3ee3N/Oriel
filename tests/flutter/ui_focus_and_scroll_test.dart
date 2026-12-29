import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_media/oriel_media.dart' as media;
import 'package:oriel_ui/src/keys.dart';
import 'package:oriel_ui/src/nav.dart';
import 'package:oriel_ui/src/prefs.dart';
import 'package:oriel_ui/src/screens/library.dart';
import 'package:oriel_ui/src/screens/season.dart';
import 'package:oriel_ui/src/session.dart';
import 'package:oriel_ui/src/theme.dart';
import 'package:oriel_ui/src/widgets/controls.dart';
import 'package:oriel_ui/src/widgets/dialog.dart';
import 'package:oriel_ui/src/widgets/grid.dart';
import 'package:oriel_ui/src/widgets/item_actions.dart';
import 'package:oriel_ui/src/widgets/row.dart';

Widget _wrap(Widget child, {String scope = 'main'}) => Directionality(
      textDirection: TextDirection.ltr,
      child: AppTheme(
        data: const AppThemeData(reduceMotion: true),
        child: Overlay(initialEntries: [OverlayEntry(builder: (_) => Scope(name: scope, child: child))]),
      ),
    );

class _FakeProvider extends Fake implements media.Provider {
  _FakeProvider({
    this.seasonsList = const [],
    this.episodesList = const [],
    this.lettersList = const [],
    this.titlesList = const [],
  });

  final List<media.Item> seasonsList;
  final List<media.Item> episodesList;
  final List<({String key, int size})> lettersList;
  final List<media.Item> titlesList;

  @override
  media.ServerInfo get server => const media.ServerInfo(id: 's1', name: 'Home', address: 'http://127.0.0.1:8096', local: true);

  @override
  media.Features get features => const media.Features(savedTracks: false, hdrFilter: false, collections: false);

  @override
  media.Watchlist? get watchlist => null;

  @override
  media.ImageSource? image(media.ArtRef ref, int w, int h, {bool blur = false, bool logo = false}) => null;

  @override
  Future<media.Item?> item(String id) async => media.Item(id: id, kind: media.Kind.show, title: 'Long Running Show');

  @override
  Future<List<media.Item>> children(String id) async => id == 'show1' ? seasonsList : episodesList;

  @override
  Future<List<({String key, int size})>> letters(String section, media.TitleQuery query) async => lettersList;

  @override
  Future<media.Paged<media.Item>> titles(String section, media.TitleQuery query, [media.PageRange? page]) async {
    final start = page?.start ?? 0;
    final size = page?.size ?? titlesList.length;
    return media.Paged(titlesList.length, titlesList.skip(start).take(size).toList());
  }

  @override
  Future<void> setWatched(String id, bool watched) async {}
}

/// Answers each item request only when the test completes it.
class _SlowProvider extends _FakeProvider {
  _SlowProvider({super.seasonsList, super.episodesList});
  final requests = <String, List<Completer<media.Item?>>>{};

  @override
  Future<media.Item?> item(String id) {
    if (id == 'show1') return super.item(id);
    final request = Completer<media.Item?>();
    (requests[id] ??= []).add(request);
    return request.future;
  }
}

void main() {
  group('Nav lifecycle & scope stack', () {
    testWidgets('disposes FocusEntry.focused, coalesces restore, and avoids synchronous current notifications in dispose', (tester) async {
      final showFirst = ValueNotifier(true);
      addTearDown(showFirst.dispose);
      final notifications = <String?>[];
      void onCurrent() => notifications.add(nav.current.value?.options.label);
      nav.current.addListener(onCurrent);
      addTearDown(() => nav.current.removeListener(onCurrent));

      await tester.pumpWidget(_wrap(
        ValueListenableBuilder<bool>(
          valueListenable: showFirst,
          builder: (_, first, _) => Row(children: [
            if (first)
              Focusable(
                key: const ValueKey('first'),
                options: const FocusOptions(label: 'first', autofocus: true),
                builder: (_, _) => const SizedBox(width: 40, height: 40),
              ),
            for (var i = 0; i < 6; i++)
              Focusable(
                key: ValueKey('item-$i'),
                options: FocusOptions(label: 'item-$i'),
                builder: (_, _) => const SizedBox(width: 40, height: 40),
              ),
          ]),
        ),
      ));
      await tester.pump();
      final firstEntry = nav.current.value!;
      expect(firstEntry.options.label, 'first');
      // Mounting 7 focusables in one build produced a single coalesced focus notification.
      expect(notifications, ['first']);

      notifications.clear();
      // Unmount the focused entry: FocusEntry.focused is disposed and nav.current
      // transitions straight to 'item-0' on the microtask with no synchronous null flicker.
      showFirst.value = false;
      await tester.pump();
      expect(() => firstEntry.focused.addListener(() {}), throwsFlutterError);
      expect(notifications, ['item-0']);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('FocusLayer pops back to its own base scope across independent scopes', (tester) async {
      nav.setScope('main', fresh: true);
      nav.pushScope('layer-a');
      await tester.pump();
      expect(nav.activeScope.value, 'layer-a');

      // Switch to an unrelated scope (e.g. OSD), open a layer there, then close it.
      nav.setScope('osd', fresh: true);
      nav.pushScope('layer-b');
      await tester.pump();
      expect(nav.activeScope.value, 'layer-b');

      nav.popScope('layer-b');
      await tester.pump();
      expect(nav.activeScope.value, 'osd');

      // Popping layer-a while on osd leaves osd active.
      nav.popScope('layer-a');
      await tester.pump();
      expect(nav.activeScope.value, 'osd');

      nav.setScope('main', fresh: true);
    });
  });

  group('KeyHandler scope awareness', () {
    testWidgets('scoped KeyHandler only runs for its active Scope while anyScope observes all scopes', (tester) async {
      final scopedHits = <RemoteKey>[];
      final globalHits = <RemoteKey>[];
      final modalOpen = ValueNotifier(false);
      addTearDown(modalOpen.dispose);

      await tester.pumpWidget(_wrap(
        KeyHandler(
          anyScope: true,
          onKey: (k) {
            globalHits.add(k);
            return false;
          },
          child: KeyHandler(
            onKey: (k) {
              scopedHits.add(k);
              return true;
            },
            child: ValueListenableBuilder<bool>(
              valueListenable: modalOpen,
              builder: (_, open, _) => Stack(children: [
                Focusable(options: const FocusOptions(label: 'base', autofocus: true), builder: (_, _) => const SizedBox(width: 20, height: 20)),
                if (open)
                  FocusLayer(
                    prefix: 'modal',
                    portal: false,
                    onBack: () => modalOpen.value = false,
                    builder: (_, _) => Focusable(options: const FocusOptions(label: 'in-modal', autofocus: true), builder: (_, _) => const SizedBox(width: 20, height: 20)),
                  ),
              ]),
            ),
          ),
        ),
        scope: 'screen-key',
      ));
      nav.setScope('screen-key', fresh: true);
      await tester.pump();

      expect(hooked(RemoteKey.digit1), isTrue);
      expect(scopedHits, [RemoteKey.digit1]);

      // Opening a FocusLayer shifts activeScope away from 'screen-key'; scoped handler must stop firing.
      modalOpen.value = true;
      await tester.pump();
      expect(nav.activeScope.value, startsWith('modal-'));
      expect(hooked(RemoteKey.digit2), isFalse);
      expect(scopedHits, [RemoteKey.digit1]);
      expect(globalHits, [RemoteKey.digit2]);

      modalOpen.value = false;
      await tester.pump();
      expect(nav.activeScope.value, 'screen-key');
      expect(hooked(RemoteKey.digit3), isTrue);
      expect(scopedHits, [RemoteKey.digit1, RemoteKey.digit3]);

      await tester.pumpWidget(const SizedBox());
      nav.setScope('main', fresh: true);
    });
  });

  group('OverlayPortal, GridController, TileRow & SingleChildScrollView scrollers', () {
    testWidgets('WatchedButton uses OverlayPortal without a Row Fragment wrapper and preserves focus across dialog open/close', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final show = media.Item(id: 'show1', kind: media.Kind.show, title: 'Severance');
      await tester.pumpWidget(_wrap(WatchedButton(item: show)));
      nav.setScope('main', fresh: true);
      await tester.pump();

      expect(find.byType(OverlayPortal), findsOneWidget);
      // Button is a direct child of OverlayPortal (no outer Row Fragment wrapper).
      expect(tester.widget<OverlayPortal>(find.byType(OverlayPortal)).child, isA<Button>());

      final buttonEntry = nav.current.value!;
      nav.select();
      await tester.pump();
      expect(find.byType(OrielDialog), findsOneWidget);
      expect(nav.activeScope.value, startsWith('dialog-'));

      // Closing the dialog returns focus to the exact same FocusEntry (Button was never remounted).
      expect(nav.back(), isTrue);
      await tester.pump();
      expect(find.byType(OrielDialog), findsNothing);
      expect(nav.current.value, same(buttonEntry));

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('GridController.jumpTo scrolls Grid and moves focus to the jumped tile', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final controller = GridController();
      final items = [for (var i = 0; i < 60; i++) media.Item(id: 'm$i', kind: media.Kind.movie, title: 'Movie $i')];
      await tester.pumpWidget(_wrap(
        SizedBox(
          width: 1488,
          height: 800,
          child: Grid(
            listKey: 'all',
            controller: controller,
            load: (start, size) async => media.Paged(items.length, items.skip(start).take(size).toList()),
            onSelect: (_) {},
          ),
        ),
      ));
      nav.setScope('main', fresh: true);
      await tester.pump();
      await tester.pump();
      expect(nav.current.value?.options.label, 'Movie 0');

      controller.jumpTo(30);
      await tester.pump();
      await tester.pump();
      expect(nav.current.value?.options.label, 'Movie 30');

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 350));
    });

    testWidgets('TileRow slides on scroll without rebuilding tiles for non-scrolling focus moves', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final items = [for (var i = 0; i < 12; i++) media.Item(id: 'm$i', kind: media.Kind.movie, title: 'Movie $i')];
      final focused = <String>[];
      await tester.pumpWidget(_wrap(
        SizedBox(
          width: 1600,
          height: 500,
          child: TileRow(
            items: items,
            group: 'r',
            autofocus: true,
            onFocus: (m) => focused.add(m.id),
            onSelect: (_) {},
          ),
        ),
      ));
      nav.setScope('main', fresh: true);
      await tester.pump();
      expect(nav.current.value?.options.label, 'Movie 0');

      // Move right 4 times past _slot (2): row shifts smoothly via SlideOffset.
      for (var i = 0; i < 4; i++) {
        expect(nav.move(Direction.right), isTrue);
        await tester.pump();
      }
      expect(nav.current.value?.options.label, 'Movie 4');
      expect(focused, containsAllInOrder(['m1', 'm2', 'm3', 'm4']));

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 350));
    });

    testWidgets('Library A–Z strip and Season tabs use SingleChildScrollView instead of OverflowBox', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final letters = [for (var i = 0; i < 26; i++) (key: String.fromCharCode(65 + i), size: 2)];
      final titles = [for (var i = 0; i < 52; i++) media.Item(id: 't$i', kind: media.Kind.movie, title: '${String.fromCharCode(65 + i ~/ 2)} Title $i')];
      final seasons = [for (var i = 1; i <= 15; i++) media.Item(id: 'se$i', kind: media.Kind.season, title: 'Season $i Long Title')];
      final episodes = [media.Item(id: 'ep1', kind: media.Kind.episode, title: 'Pilot', number: 1)];

      session.setProvider(_FakeProvider(
        seasonsList: seasons,
        episodesList: episodes,
        lettersList: letters,
        titlesList: titles,
      ));
      addTearDown(() => session.setProvider(null));

      final key = '${session.user?.id}/${session.serverId}/lib1';
      prefs.saveLibraryState(key, const LibraryState(view: LibraryView.library));
      await tester.pumpWidget(_wrap(const LibraryPage(section: 'lib1', title: 'Movies', type: media.LibraryKind.movie)));
      nav.setScope('main', fresh: true);
      await tester.pump();
      await tester.pump();

      expect(find.byType(OverflowBox), findsNothing);
      expect(find.byType(SingleChildScrollView), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_wrap(const Season(show: 'show1', season: 'se1')));
      nav.setScope('main', fresh: true);
      await tester.pump();
      await tester.pump();

      expect(find.byType(OverflowBox), findsNothing);
      expect(find.byType(SingleChildScrollView), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('Season keeps the track and format pills until the next episode\'s details arrive', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      media.Item episode(int n) => media.Item(id: 'ep$n', kind: media.Kind.episode, title: 'Part $n', number: n);
      media.Item full(int n, String language) => media.Item(
            id: 'ep$n',
            kind: media.Kind.episode,
            title: 'Part $n',
            number: n,
            versions: [
              media.Version(
                id: 'v$n',
                thumbs: false,
                resolution: '4k',
                audio: [
                  media.AudioStream(id: 1, selected: true, language: language, codec: 'eac3', channels: '5.1'),
                  const media.AudioStream(id: 2, selected: false, language: 'fr', codec: 'eac3', channels: '5.1'),
                ],
              ),
            ],
          );
      final provider = _SlowProvider(
        seasonsList: [media.Item(id: 's1', kind: media.Kind.season, title: 'Season 1', number: 1)],
        episodesList: [for (var n = 1; n <= 3; n++) episode(n)],
      );
      session.setProvider(provider);
      addTearDown(() => session.setProvider(null));
      List<String?> pills() => tester.widgetList<Chip>(find.byType(Chip)).map((c) => c.value).toList();

      await tester.pumpWidget(_wrap(const Season(show: 'show1', season: 's1')));
      nav.setScope('main', fresh: true);
      await tester.pumpAndSettle();
      expect(pills(), isEmpty);
      provider.requests['ep1']!.single.complete(full(1, 'en'));
      await tester.pumpAndSettle();
      expect(pills(), [startsWith('English')]);
      expect(find.text('4K'), findsOneWidget);

      // The next episode shows, but its details are still on the way.
      expect(nav.move(Direction.right), isTrue);
      await tester.pump(const Duration(milliseconds: 400));
      expect(provider.requests['ep2'], hasLength(1));
      expect(pills(), [startsWith('English')]);
      expect(find.text('4K'), findsOneWidget);
      await tester.widget<Chip>(find.byType(Chip)).onSelect();
      await tester.pumpAndSettle();
      expect(find.text('French'), findsNothing);

      provider.requests['ep2']!.single.complete(full(2, 'de'));
      await tester.pumpAndSettle();
      expect(pills(), [startsWith('German')]);
      await tester.widget<Chip>(find.byType(Chip)).onSelect();
      await tester.pumpAndSettle();
      expect(find.text('French'), findsOneWidget);
      nav.back();
      await tester.pumpAndSettle();

      // An episode whose details fail to load shows no other episode's pills.
      expect(nav.move(Direction.right), isTrue);
      await tester.pump(const Duration(milliseconds: 400));
      provider.requests['ep3']!.single.completeError(StateError('boom'));
      await tester.pumpAndSettle();
      expect(pills(), isEmpty);
      expect(find.text('4K'), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });
  });
}
