import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_kodi/oriel_kodi.dart' show AppState, EndReason, Mode, PlayerState, Store;
import 'package:oriel_media/oriel_media.dart' show Item, Kind, Marker, MarkerKind, MediaRow, PlayState, PlaybackBackend, Provider, Queue, QueueEntry, Ref, ServerInfo, Version;
import 'package:oriel_plex/src/convert.dart' as plex;
import 'package:oriel_ui/src/data.dart';
import 'package:oriel_ui/src/keys.dart';
import 'package:oriel_ui/src/nav.dart';
import 'package:oriel_ui/src/player/playback.dart';
import 'package:oriel_ui/src/player/view.dart';
import 'package:oriel_ui/src/prefs.dart';
import 'package:oriel_ui/src/screens/osd.dart';
import 'package:oriel_ui/src/screens/postplay.dart';
import 'package:oriel_ui/src/screens/settings.dart';
import 'package:oriel_ui/src/theme.dart';

AppState _state(
  PlayerState state, {
  Mode mode = Mode.osd,
  String? session,
  double time = 0,
  double? duration,
  EndReason? ended,
}) =>
    AppState.fromJson({
      'mode': mode.name,
      'player': {
        'state': state.name,
        'session': session,
        'time': time,
        'duration': duration,
        'ended': ended?.name,
      },
    });

Playback _playback({
  required Item item,
  List<Marker> credits = const [],
  Marker? intro,
  String? entry,
}) {
  final sorted = credits.where((m) => m.end > m.start).toList()..sort((a, b) => a.start.compareTo(b.start));
  final finalMarker = sorted.where((m) => m.isFinal && !sorted.any((o) => !identical(o, m) && o.start >= m.end)).lastOrNull;
  return Playback(
    id: 'sess-1',
    item: item,
    heading: item.title,
    subheading: '',
    audio: const [],
    subtitles: const [],
    audioId: 0,
    subtitleId: 0,
    intro: intro,
    credits: finalMarker,
    allCredits: sorted,
    entry: entry,
    chapters: const [],
    hasThumbs: false,
    quality: 0,
    version: 0,
  );
}

class _MemoryStore extends Fake implements Store {
  final saved = <Map<String, Object?>>[];

  @override
  Future<void> save(Map<String, Object?> changes) async => saved.add(Map.of(changes));
}

class _FakePlaybackBackend extends Fake implements PlaybackBackend {
  final reports = <({String itemId, PlayState state, int time})>[];
  final watched = <String>[];

  @override
  Future<void> report({
    required Item item,
    required String session,
    String? entry,
    required PlayState state,
    required int time,
    required int duration,
  }) async {
    reports.add((itemId: item.id, state: state, time: time));
  }

  @override
  Future<bool> ensureWatched(Item item, [int version = 0]) async {
    watched.add(item.id);
    return false;
  }

  Future<Queue>? window;

  @override
  Future<Queue> around(String queue, [String? entry]) async =>
      window ?? Queue(id: queue, total: 2, start: 0, shuffled: false, entries: const []);
}

class _FakeRelatedProvider extends Fake implements Provider {
  _FakeRelatedProvider({Map<String, Item>? items}) : _items = items ?? const {};
  final Map<String, Item> _items;
  final requestedItems = <String>[];

  @override
  ServerInfo get server => const ServerInfo(id: 's1', name: 'Server', local: true, address: 'http://127.0.0.1');

  @override
  final _FakePlaybackBackend playback = _FakePlaybackBackend();

  @override
  Future<Item?> item(String id) async {
    requestedItems.add(id);
    return _items[id];
  }

  @override
  Future<List<MediaRow>> related(String id) async => const [];
}

void main() {
  setUp(() {
    prefs.load(const {});
  });

  tearDown(() {
    prefs.load(const {});
  });

  group('Plex marker final parsing', () {
    test('accepts bool true, int 1, and string "1" as final credits', () {
      final parsed = plex.item({
        'ratingKey': '100',
        'type': 'episode',
        'title': 'Multi Credits',
        'Marker': [
          {'type': 'credits', 'startTimeOffset': 100000, 'endTimeOffset': 120000},
          {'type': 'credits', 'startTimeOffset': 130000, 'endTimeOffset': 150000, 'final': false},
          {'type': 'credits', 'startTimeOffset': 160000, 'endTimeOffset': 180000, 'final': true},
          {'type': 'credits', 'startTimeOffset': 190000, 'endTimeOffset': 210000, 'final': 1},
          {'type': 'credits', 'startTimeOffset': 220000, 'endTimeOffset': 240000, 'final': '1'},
        ],
      });
      final markers = parsed.markers!;
      expect(markers.map((m) => m.isFinal).toList(), [false, false, true, true, true]);
    });
  });

  group('Prefs credits & Up Next mutual exclusion', () {
    test('Up next waits for the video to finish by default', () {
      final p = Prefs(settings: _MemoryStore());
      addTearDown(p.dispose);
      expect(p.upNextWhen, UpNextWhen.whenFinished);
      p.load({});
      expect(p.upNextWhen, UpNextWhen.whenFinished);
      p.load({'upNextWhen': 'finalCredits'});
      expect(p.upNextWhen, UpNextWhen.finalCredits);
    });

    test('Immediate and During final credits exclude each other', () {
      final p = Prefs(settings: _MemoryStore());
      addTearDown(p.dispose);
      expect(p.skipCredits, CreditsMode.manual);
      p.setUpNextWhen(UpNextWhen.finalCredits);
      expect(p.autoPlay, isTrue);
      expect(p.autoPlayCountdown, 10);

      // Picking Immediate (0) switches Show Up Next to When video finishes.
      p.setAutoPlayCountdown(0);
      expect(p.autoPlayCountdown, 0);
      expect(p.upNextWhen, UpNextWhen.whenFinished);

      // Picking During final credits while Immediate switches countdown to 5 s.
      p.setUpNextWhen(UpNextWhen.finalCredits);
      expect(p.upNextWhen, UpNextWhen.finalCredits);
      expect(p.autoPlayCountdown, 5);

      // Loading an invalid persisted combo normalizes Show Up Next to When video finishes.
      p.load({'upNextWhen': 'finalCredits', 'autoPlayCountdown': 0});
      expect(p.autoPlayCountdown, 0);
      expect(p.upNextWhen, UpNextWhen.whenFinished);
    });
  });

  group('PlayerController credits & Post-Play matrix', () {
    final ep1 = Item(id: 'ep1', kind: Kind.episode, title: 'Pilot', duration: 600000);
    final ep2 = Item(id: 'ep2', kind: Kind.episode, title: 'Second', duration: 600000);
    final movie = Item(id: 'm1', kind: Kind.movie, title: 'Interstellar', duration: 600000);
    final clip = Item(id: 'c1', kind: Kind.clip, title: 'Trailer', duration: 120000);
    final queue = Queue(
      id: 'q1',
      total: 2,
      start: 0,
      shuffled: false,
      entries: [QueueEntry('e1', ep1), QueueEntry('e2', ep2)],
    );

    test('non-final credits never open Post-Play and follow Off / Manually / Automatically for both movies and episodes', () {
      const midCredits = Marker(MarkerKind.credits, 400000, 440000, isFinal: false);
      for (final item in [movie, ep1]) {
        final controller = PlayerController();
        addTearDown(controller.dispose);
        controller.setForTest(
          queue: item == ep1 ? queue : null,
          current: _playback(item: item, credits: const [midCredits], entry: item == ep1 ? 'e1' : null),
        );

        // Off: shows nothing.
        prefs.load({'skipCredits': 'off', 'upNextWhen': 'finalCredits'});
        controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 410, duration: 600));
        expect(controller.prompt.value, isNull);
        expect(controller.postPlay.value, isNull);

        // Manually: shows Prompt.credits with no countdown.
        prefs.load({'skipCredits': 'manual', 'upNextWhen': 'finalCredits'});
        controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 411, duration: 600));
        expect(controller.prompt.value, Prompt.credits);
        expect(controller.creditsIn.value, isNull);
        expect(controller.postPlay.value, isNull);

        // Automatically: shows Prompt.credits with 5 s countdown.
        controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 300, duration: 600));
        prefs.load({'skipCredits': 'auto', 'upNextWhen': 'finalCredits'});
        controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 405, duration: 600));
        expect(controller.prompt.value, Prompt.credits);
        expect(controller.creditsIn.value, creditsAfter);
        expect(controller.postPlay.value, isNull);
      }
    });

    test('multiple credits segments: dismissing mid-credits does not suppress final credits, and only the last final marker is treated as final', () {
      const midCredits = Marker(MarkerKind.credits, 400000, 440000, isFinal: true); // Bad server data: both marked final.
      const finalCredits = Marker(MarkerKind.credits, 520000, 600000, isFinal: true);
      final controller = PlayerController();
      addTearDown(controller.dispose);
      final pb = _playback(item: ep1, credits: const [midCredits, finalCredits], entry: 'e1');
      expect(pb.isFinalCredits(midCredits), isFalse);
      expect(pb.isFinalCredits(finalCredits), isTrue);

      controller.setForTest(queue: queue, current: pb);
      prefs.load({'skipCredits': 'manual', 'upNextWhen': 'finalCredits'});

      // Mid-credits shows Skip credits, NOT Post-Play.
      controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 405, duration: 600));
      expect(controller.prompt.value, Prompt.credits);
      expect(controller.postPlay.value, isNull);

      // Dismissing mid-credits hides it for that segment only.
      controller.dismissPrompt();
      expect(controller.prompt.value, isNull);
      controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 410, duration: 600));
      expect(controller.prompt.value, isNull);

      // Post-credits scene plays undisturbed.
      controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 480, duration: 600));
      expect(controller.prompt.value, isNull);
      expect(controller.postPlay.value, isNull);

      // Final credits opens Post-Play PiP cleanly even though mid-credits was dismissed.
      controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 525, duration: 600));
      expect(controller.prompt.value, isNull);
      expect(controller.postPlay.value, isNotNull);
      expect(controller.postPlay.value!.live, isTrue);
      expect(controller.postPlay.value!.next?.item.id, 'ep2');
    });

    test('final credits with When video finishes uses Skip credits and opens Post-Play on EOF', () {
      const finalCredits = Marker(MarkerKind.credits, 540000, 600000, isFinal: true);
      final controller = PlayerController();
      addTearDown(controller.dispose);
      controller.setForTest(queue: queue, current: _playback(item: ep1, credits: const [finalCredits], entry: 'e1'));

      prefs.load({'upNextWhen': 'whenFinished', 'skipCredits': 'auto'});

      // Enters final credits -> Skip credits with 5 s countdown, NOT Post-Play PiP.
      controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 545, duration: 600));
      expect(controller.prompt.value, Prompt.credits);
      expect(controller.creditsIn.value, creditsAfter);
      expect(controller.postPlay.value, isNull);

      // Accepting Skip credits stops cleanly and transitions to full-screen Post-Play.
      controller.acceptPrompt();
      controller.handleState(_state(PlayerState.idle, mode: Mode.browse, session: 'sess-1', time: 545, duration: 600, ended: EndReason.stopped));
      expect(controller.current, isNull);
      expect(controller.postPlay.value, isNotNull);
      expect(controller.postPlay.value!.live, isFalse);
      expect(controller.postPlay.value!.next?.item.id, 'ep2');
      expect(controller.postPlayIn.value, prefs.autoPlayCountdown);
    });

    test('manual seek into or just before credits suppresses auto-skip to manual button until leaving', () {
      const midCredits = Marker(MarkerKind.credits, 400000, 440000, isFinal: false);
      final controller = PlayerController();
      addTearDown(controller.dispose);
      controller.setForTest(current: _playback(item: movie, credits: const [midCredits]));
      prefs.load({'skipCredits': 'auto'});

      // Manual scrub to 3 s before mid-credits start (inside [start - 5 s, end]).
      controller.seekTo(397);
      controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 398, duration: 600));
      expect(controller.prompt.value, isNull);

      // Entering mid-credits shows manual Skip credits button with NO countdown.
      controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 402, duration: 600));
      expect(controller.prompt.value, Prompt.credits);
      expect(controller.creditsIn.value, isNull);

      // Leaving past end and rewinding far before clears suppression; re-entering arms countdown.
      controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 300, duration: 600));
      controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 405, duration: 600));
      expect(controller.prompt.value, Prompt.credits);
      expect(controller.creditsIn.value, creditsAfter);
    });

    test('no credits markers: never shows a 30 s pre-end popup, opens Post-Play on natural EOF', () {
      final controller = PlayerController();
      addTearDown(controller.dispose);
      controller.setForTest(queue: queue, current: _playback(item: ep1, entry: 'e1'));

      controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 580, duration: 600));
      expect(controller.prompt.value, isNull);
      expect(controller.postPlay.value, isNull);

      controller.handleState(_state(PlayerState.idle, mode: Mode.browse, session: 'sess-1', time: 600, duration: 600, ended: EndReason.ended));
      expect(controller.postPlay.value, isNotNull);
      expect(controller.postPlay.value!.live, isFalse);
      expect(controller.postPlay.value!.next?.item.id, 'ep2');
      expect(controller.postPlayIn.value, prefs.autoPlayCountdown);
    });

    test('natural EOF during live Post-Play PiP transitions live -> false without losing Post-Play', () {
      prefs.load({'upNextWhen': 'finalCredits'});
      const finalCredits = Marker(MarkerKind.credits, 540000, 600000, isFinal: true);
      final controller = PlayerController();
      addTearDown(controller.dispose);
      controller.setForTest(queue: queue, current: _playback(item: ep1, credits: const [finalCredits], entry: 'e1'));

      controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 545, duration: 600));
      expect(controller.postPlay.value?.live, isTrue);
      expect(controller.postPlayIn.value, 10);

      controller.handleState(_state(PlayerState.idle, mode: Mode.browse, session: 'sess-1', time: 600, duration: 600, ended: EndReason.ended));
      expect(controller.postPlay.value, isNotNull);
      expect(controller.postPlay.value!.live, isFalse);
      expect(controller.postPlay.value!.next?.item.id, 'ep2');
      expect(controller.postPlayIn.value, isNotNull);
    });

    test('autoPlay off shows Post-Play without countdown; Immediate (0 s) skips Post-Play on EOF', () {
      final controller = PlayerController();
      addTearDown(controller.dispose);
      controller.setForTest(queue: queue, current: _playback(item: ep1, entry: 'e1'));

      prefs.load({'autoPlay': false});
      controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 590, duration: 600));
      controller.handleState(_state(PlayerState.idle, mode: Mode.browse, session: 'sess-1', time: 600, duration: 600, ended: EndReason.ended));
      expect(controller.postPlay.value, isNotNull);
      expect(controller.postPlayIn.value, isNull);

      // Immediate auto-play (countdown == 0) starts next without opening Post-Play.
      prefs.load({'autoPlay': true, 'autoPlayCountdown': 0});
      controller.setForTest(queue: queue, current: _playback(item: ep1, entry: 'e1'));
      controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 590, duration: 600));
      controller.handleState(_state(PlayerState.idle, mode: Mode.browse, session: 'sess-1', time: 600, duration: 600, ended: EndReason.ended));
      expect(controller.postPlay.value, isNull);
    });

    test('clips never open Post-Play during final credits or on EOF', () {
      prefs.load({'upNextWhen': 'finalCredits'});
      const finalCredits = Marker(MarkerKind.credits, 100000, 120000, isFinal: true);
      final controller = PlayerController();
      addTearDown(controller.dispose);
      controller.setForTest(current: _playback(item: clip, credits: const [finalCredits]));

      controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 105, duration: 120));
      expect(controller.postPlay.value, isNull);
      controller.handleState(_state(PlayerState.idle, mode: Mode.browse, session: 'sess-1', time: 120, duration: 120, ended: EndReason.ended));
      expect(controller.postPlay.value, isNull);
    });

    test('playPostPlayNext during live PiP stops first, then starts the next entry', () async {
      prefs.load({'upNextWhen': 'finalCredits'});
      const finalCredits = Marker(MarkerKind.credits, 540000, 600000, isFinal: true);
      final fullEp2 = Item(
        id: 'ep2',
        kind: Kind.episode,
        title: 'Second',
        duration: 600000,
        versions: const [Version(id: 'v2', duration: 600000, thumbs: false)],
      );
      for (final endReason in [EndReason.stopped, EndReason.ended]) {
        final provider = _FakeRelatedProvider(items: {'ep2': fullEp2});
        final controller = PlayerController();
        addTearDown(controller.dispose);
        controller.setForTest(
          queue: queue,
          source: provider,
          current: _playback(item: ep1, credits: const [finalCredits], entry: 'e1'),
        );

        controller.handleState(_state(PlayerState.playing, mode: Mode.pip, session: 'sess-1', time: 545, duration: 600));
        expect(controller.postPlay.value?.live, isTrue);

        controller.playPostPlayNext();
        await Future<void>.delayed(Duration.zero);
        expect(controller.postPlay.value, isNull);
        expect(provider.requestedItems, isEmpty);

        // Once Kodi stops (or hits natural EOF before stop arrives), ep1 is marked complete and ep2 starts.
        controller.handleState(_state(PlayerState.idle, mode: Mode.browse, session: 'sess-1', time: 546, duration: 600, ended: endReason));
        await Future<void>.delayed(Duration.zero);
        expect(controller.postPlay.value, isNull);
        expect(provider.playback.reports.any((r) => r.itemId == 'ep1' && r.state == PlayState.stopped && r.time == 600000), isTrue);
        expect(provider.playback.watched, contains('ep1'));
        expect(provider.requestedItems, ['ep2']);
      }
    });

    test('playPostPlayNext after EOF starts the next entry immediately', () async {
      final fullEp2 = Item(
        id: 'ep2',
        kind: Kind.episode,
        title: 'Second',
        duration: 600000,
        versions: const [Version(id: 'v2', duration: 600000, thumbs: false)],
      );
      final provider = _FakeRelatedProvider(items: {'ep2': fullEp2});
      final controller = PlayerController();
      addTearDown(controller.dispose);
      controller.setForTest(
        queue: queue,
        source: provider,
        current: _playback(item: ep1, entry: 'e1'),
      );

      controller.handleState(_state(PlayerState.playing, mode: Mode.video, session: 'sess-1', time: 599, duration: 600));
      controller.handleState(_state(PlayerState.idle, mode: Mode.browse, session: 'sess-1', time: 600, duration: 600, ended: EndReason.ended));
      expect(controller.postPlay.value?.live, isFalse);

      controller.playPostPlayNext();
      await Future<void>.delayed(Duration.zero);
      expect(controller.postPlay.value, isNull);
      expect(provider.requestedItems, ['ep2']);
    });
  });

  group('PostPlay & OSD widgets', () {
    testWidgets('Playback settings explain only changes that affect the other choice', (tester) async {
      prefs.load({'upNextWhen': 'finalCredits'});
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      Future<void> check(String setting, String hint, bool visible) async {
        await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: Overlay.wrap(child: const Settings())));
        final row = tester.widgetList<Focusable>(find.byType(Focusable)).singleWhere((w) => w.options.label == setting);
        await row.options.onSelect!();
        await tester.pumpAndSettle();
        expect(find.text(hint), visible ? findsOneWidget : findsNothing);
        await tester.pumpWidget(const SizedBox());
      }

      const immediate = 'Sets Show Up next to “When the video finishes”.';
      const delay = 'Sets the countdown to 5 s.';
      await check('Countdown', immediate, true);
      await check('Show Up next', delay, false);
      prefs.load({'autoPlayCountdown': 0, 'upNextWhen': 'whenFinished'});
      await check('Countdown', immediate, false);
      await check('Show Up next', delay, true);
    });

    testWidgets('With nothing queued, Watch credits and Replay appear only on the video', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(() => player.setForTest());

      player.postPlay.value = PostPlayState(
        finished: Item(id: 'm1', kind: Kind.movie, title: 'Film'),
        live: true,
        source: _FakeRelatedProvider(),
      );
      await tester.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: PostPlay()));
      await tester.pump();
      expect(nav.current.value?.options.label, 'Close');
      expect(nav.move(Direction.left), isTrue);
      await tester.pump();
      expect(find.text('Watch credits'), findsOneWidget);
      expect(find.text('Finished'), findsNothing);

      player.postPlay.value = player.postPlay.value!.copyWith(live: false);
      await tester.pump();
      expect(nav.current.value?.options.label, 'Replay');
      expect(find.text('Replay'), findsOneWidget);
      expect(find.text('Finished'), findsNothing);
    });

    testWidgets('Moving before the next entry loads prevents autoplay but keeps Play now', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(() => player.setForTest());

      final first = QueueEntry('e1', Item(id: '1', kind: Kind.movie, title: 'First'));
      final next = QueueEntry('e2', Item(id: '2', kind: Kind.movie, title: 'Second'));
      Queue queue(List<QueueEntry> entries) => Queue(id: 'q', total: 2, start: 0, shuffled: false, entries: entries);
      final window = Completer<Queue>();
      final source = _FakeRelatedProvider();
      source.playback.window = window.future;
      player.setForTest(queue: queue([first]), source: source);
      player.loadAround(first.entry);
      player.postPlay.value = PostPlayState(finished: first.item, entry: first.entry, live: true, source: source);
      await tester.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: PostPlay()));
      await tester.pump();
      expect(hooked(RemoteKey.left), isFalse);
      expect(nav.move(Direction.left), isTrue);
      window.complete(queue([first, next]));
      await tester.pump();
      await tester.pump();
      expect(nav.current.value?.options.label, 'Watch credits');
      expect(find.text('Play now'), findsOneWidget);
      expect(player.postPlayIn.value, isNull);
    });

    testWidgets('Up next shows the movie runtime once', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(() => player.setForTest());

      player.postPlay.value = PostPlayState(
        finished: Item(id: 'm1', kind: Kind.movie, title: 'First'),
        next: QueueEntry('e2', Item(id: 'm2', kind: Kind.movie, title: 'Second', year: 2025, duration: 7380000)),
        live: false,
        source: _FakeRelatedProvider(),
      );
      await tester.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: Scope(name: 'postplay', child: PostPlay())));
      await tester.pump();
      expect(find.text('2025 · 2 h 3 min'), findsOneWidget);
    });

    testWidgets('PlaybackView keeps postplay scope across live -> post-EOF handoff and cancels countdown on arrow', (tester) async {
      prefs.load({'upNextWhen': 'finalCredits'});
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final ep1 = Item(id: 'ep1', kind: Kind.episode, title: 'Pilot', duration: 600000, show: const Ref('show-1', title: 'Show'));
      final ep2 = Item(id: 'ep2', kind: Kind.episode, title: 'Second', duration: 600000, show: const Ref('show-1', title: 'Show'));
      final queue = Queue(
        id: 'q1',
        total: 2,
        start: 0,
        shuffled: false,
        entries: [QueueEntry('e1', ep1), QueueEntry('e2', ep2)],
      );
      const finalCredits = Marker(MarkerKind.credits, 540000, 600000, isFinal: true);
      player.setForTest(queue: queue, source: _FakeRelatedProvider(), current: _playback(item: ep1, credits: const [finalCredits], entry: 'e1'));
      addTearDown(() {
        player.setForTest();
        appState.value = AppState.initial;
        appSteady.value = AppState.initial;
        nav.setScope('main');
      });

      final liveState = _state(PlayerState.playing, mode: Mode.pip, session: 'sess-1', time: 545, duration: 600);
      appState.value = liveState;
      appSteady.value = liveState;
      player.handleState(liveState);

      Future<void> pumpView(Mode mode) async {
        await tester.pumpWidget(Directionality(
          textDirection: TextDirection.ltr,
          child: AppTheme(
            data: const AppThemeData(),
            child: PlaybackView(
              mode: mode,
              postPlay: player.postPlay.value != null,
              page: 'main',
              browse: const SizedBox(),
              controls: const Osd(),
              postPlayView: const PostPlay(),
            ),
          ),
        ));
        await tester.pump();
      }

      await pumpView(Mode.pip);
      expect(find.text('Second · 10 min'), findsOneWidget);
      expect(find.textContaining('Starts in 10 s'), findsOneWidget);
      expect(find.text('10'), findsNothing);
      expect(find.text('Play now'), findsOneWidget);
      expect(nav.activeScope.value, 'postplay');
      expect(nav.current.value?.options.label, 'Play now');
      expect(player.postPlayIn.value, 10);

      // The small window's label sits over the video, focused or not.
      Rect window() => tester.getRect(find.byKey(const ValueKey('postplay-video')));
      bool inside(String text) => window().expandToInclude(tester.getRect(find.text(text))) == window();
      expect(inside('Watch credits'), isTrue);
      expect(nav.move(Direction.left), isTrue);
      await tester.pump();
      expect(nav.current.value?.options.label, 'Watch credits');
      expect(inside('Watch credits'), isTrue);
      expect(nav.move(Direction.right), isTrue);
      await tester.pump();
      expect(nav.current.value?.options.label, 'Play now');

      // Navigating right cancels the countdown and moves focus onto Go to show.
      expect(hooked(RemoteKey.right), isFalse);
      expect(player.postPlayIn.value, isNull);
      expect(nav.move(Direction.right), isTrue);
      await tester.pump();
      expect(nav.current.value?.options.label, 'Go to show');

      // Seamless handoff to Mode.browse on EOF keeps postplay scope AND focus on Go to show.
      final eofState = _state(PlayerState.idle, mode: Mode.browse, session: 'sess-1', time: 600, duration: 600, ended: EndReason.ended);
      appState.value = eofState;
      appSteady.value = eofState;
      player.handleState(eofState);
      await pumpView(Mode.browse);
      expect(nav.activeScope.value, 'postplay');
      expect(nav.current.value?.options.label, 'Go to show');
      expect(find.text('Replay'), findsOneWidget);
      expect(inside('Replay'), isTrue);
      expect(find.text('Play now'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Osd renders Skip credits prompt with countdown fill', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final movie = Item(id: 'm1', kind: Kind.movie, title: 'Film', duration: 600000);
      const midCredits = Marker(MarkerKind.credits, 400000, 440000, isFinal: false);
      prefs.load({'skipCredits': 'auto'});
      player.setForTest(current: _playback(item: movie, credits: const [midCredits]));
      addTearDown(() {
        player.setForTest();
        appState.value = AppState.initial;
        appSteady.value = AppState.initial;
        nav.setScope('main');
      });

      final s = _state(PlayerState.playing, mode: Mode.osd, session: 'sess-1', time: 405, duration: 600);
      appState.value = s;
      appSteady.value = s;
      player.handleState(s);

      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: AppTheme(
          data: const AppThemeData(),
          child: const Scope(name: 'osd', child: Osd()),
        ),
      ));
      await tester.pump();
      expect(find.text('Skip credits'), findsOneWidget);
      expect(find.text('$creditsAfter'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
