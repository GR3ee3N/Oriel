import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart' as media;
import 'package:oriel_ui/src/actions.dart';
import 'package:oriel_ui/src/app.dart';
import 'package:oriel_ui/src/data.dart';
import 'package:oriel_ui/src/fonts.dart';
import 'package:oriel_ui/src/i18n.dart';
import 'package:oriel_ui/src/nav.dart';
import 'package:oriel_ui/src/player/chapters.dart';
import 'package:oriel_ui/src/player/playback.dart';
import 'package:oriel_ui/src/router.dart';
import 'package:oriel_ui/src/screens/home.dart';
import 'package:oriel_ui/src/screens/osd.dart';
import 'package:oriel_ui/src/screens/osd_strip.dart';
import 'package:oriel_ui/src/screens/screensaver.dart';
import 'package:oriel_ui/src/screens/season.dart';
import 'package:oriel_ui/src/screens/show.dart';
import 'package:oriel_ui/src/screens/splash.dart';
import 'package:oriel_ui/src/session.dart';
import 'package:oriel_ui/src/spoilers.dart';
import 'package:oriel_ui/src/theme.dart';
import 'package:oriel_ui/src/widgets/controls.dart';
import 'package:oriel_ui/src/widgets/dialog.dart';
import 'package:oriel_ui/src/widgets/info.dart';
import 'package:oriel_ui/src/widgets/row.dart';
import 'package:oriel_ui/src/widgets/status.dart';

class _ShowProvider extends Fake implements media.Provider {
  _ShowProvider({
    required this.showItem,
    required this.seasonsList,
    required this.episodesBySeason,
    this.details = const {},
    this.failTargetItem = false,
  });

  media.Item showItem;
  List<media.Item> seasonsList;
  Map<String, List<media.Item>> episodesBySeason;
  Map<String, media.Item> details;
  bool failTargetItem;
  final itemCalls = <String, int>{};
  final childrenCalls = <String, int>{};

  @override
  media.ServerInfo get server => const media.ServerInfo(id: 's1', name: 'Home', address: 'http://127.0.0.1:8096', local: true);

  @override
  media.Features get features => const media.Features(savedTracks: false, hdrFilter: false, collections: false);

  @override
  media.Watchlist? get watchlist => null;

  @override
  media.ImageSource? image(media.ArtRef ref, int w, int h, {bool blur = false, bool logo = false}) => null;

  @override
  Future<media.Item?> item(String id) async {
    itemCalls[id] = (itemCalls[id] ?? 0) + 1;
    if (id == showItem.id) return showItem;
    if (failTargetItem) throw StateError('boom');
    return details[id];
  }

  @override
  Future<List<media.Item>> children(String id) async {
    childrenCalls[id] = (childrenCalls[id] ?? 0) + 1;
    if (id == showItem.id) return seasonsList;
    return episodesBySeason[id] ?? const [];
  }

  @override
  Future<List<media.MediaRow>> related(String id) async => const [];

  @override
  Future<List<media.MediaRow>> home() async => const [];
}

class _OsdProvider extends Fake implements media.Provider {
  _OsdProvider(this.playback);

  @override
  final media.PlaybackBackend playback;

  @override
  media.ImageSource? image(media.ArtRef ref, int w, int h, {bool blur = false, bool logo = false}) => null;

  @override
  Future<List<media.MediaRow>> home() async => const [];
}

class _OsdPlayback extends Fake implements media.PlaybackBackend {
  _OsdPlayback(this.onThumbs);
  final Future<media.Thumbs?> Function(media.Item item, int version) onThumbs;

  @override
  Future<media.Thumbs?> thumbs(media.Item item, int version) => onThumbs(item, version);
}

class _StaticThumbs implements media.Thumbs {
  _StaticThumbs(this.getFrame);
  final media.Frame? Function() getFrame;

  @override
  media.Frame? frameAt(double seconds) => getFrame();
}

class _SessionProvider extends Fake implements media.Provider {
  _SessionProvider({
    required this.server,
    required this.onLibraries,
    this.onItem,
    this.onHome,
  });

  @override
  final media.ServerInfo server;
  final Future<List<media.Library>> Function() onLibraries;
  final Future<media.Item?> Function(String id)? onItem;
  final Future<List<media.MediaRow>> Function()? onHome;

  @override
  media.Watchlist? get watchlist => null;

  @override
  media.MediaSource mediaSource() => media.MediaSource('http://127.0.0.1:8096', const {});

  @override
  Future<List<media.Library>> libraries() => onLibraries();

  @override
  Future<media.Paged<media.Item>> playlists([media.PageRange? page]) async => const media.Paged(0, []);

  @override
  Future<media.Item?> item(String id) => onItem?.call(id) ?? Future.value(null);

  @override
  Future<List<media.MediaRow>> home() => onHome?.call() ?? Future.value(const []);

  @override
  media.ImageSource? image(media.ArtRef ref, int w, int h, {bool blur = false, bool logo = false}) => null;
}

class _SessionAccount extends Fake implements media.Account {
  _SessionAccount({
    required this.profilesList,
    required this.serversList,
    required this.onConnect,
    this.onSignOut,
  });

  final List<media.Profile> profilesList;
  final List<media.ServerChoice> serversList;
  final Future<media.Provider> Function(String id) onConnect;
  final Future<void> Function()? onSignOut;

  @override
  bool get addsProfiles => false;

  @override
  media.AddressStep? get address => null;

  @override
  media.PasswordStep? get password => null;

  @override
  media.ServerProfilesStep? get serverProfiles => null;

  @override
  Future<bool> restore() async => true;

  @override
  Future<void> signIn(void Function(media.SignInCode) onCode, media.Cancel cancel) async {
    onCode(const media.SignInCode(code: 'ABCD', title: 'Sign in', hint: 'hint'));
    await cancel.whenCancelled;
  }

  @override
  Future<void> signOut() async => onSignOut?.call();

  @override
  Future<List<media.Profile>> profiles() async => profilesList;

  @override
  String? lastProfile() => profilesList.firstOrNull?.id;

  @override
  Future<media.Profile?> resume(bool auto) async => auto ? profilesList.firstOrNull : null;

  @override
  Future<media.Profile> useAccount() async => profilesList.first;

  @override
  Future<media.Profile> pick(media.Profile user, [String? pin]) async => user;

  @override
  Future<List<media.ServerChoice>> servers() async => serversList;

  @override
  String? savedServer() => serversList.firstOrNull?.id;

  @override
  Future<void> saveServer(String id) async {}

  @override
  Future<media.Provider> connect(String id) => onConnect(id);

  @override
  void dispose() {}
}

class _OfflineAccount extends Fake implements media.Account, media.AddressStep {
  @override
  media.AddressStep get address => this;
  @override
  bool get optional => true;
  @override
  bool known() => false;
  @override
  bool get addsProfiles => false;
  @override
  media.PasswordStep? get password => null;
  @override
  Future<bool> restore() async => false;
  @override
  Future<void> signIn(void Function(media.SignInCode) show, media.Cancel cancel) async => throw const media.ServerError(503, 'unavailable');
  @override
  void dispose() {}
}

class _FakeBundle extends CachingAssetBundle {
  // Minimal valid 1x1 transparent PNG.
  static final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  );

  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(_png);
}

class _MemStore extends Fake implements Store {
  _MemStore([Map<String, Object?> initial = const {}]) : _data = Map.of(initial);
  final Map<String, Object?> _data;

  @override
  Future<Map<String, Object?>> load() async => Map.of(_data);

  @override
  Future<void> save(Map<String, Object?> changes) async {
    _data.addAll(changes);
    _data.removeWhere((_, v) => v == null);
  }
}

Widget _wrap(Widget child, {String scope = 'main'}) => Directionality(
      textDirection: TextDirection.ltr,
      child: AppTheme(
        data: const AppThemeData(reduceMotion: true),
        child: SizedBox(
          key: pageKey,
          width: 1920,
          height: 1080,
          child: Overlay.wrap(child: Scope(name: scope, child: child)),
        ),
      ),
    );

Playback _playback(
  String id,
  media.Item item, {
  String? entry,
  List<ChapterMark> chapters = const [],
  media.Marker? intro,
  List<media.Marker> allCredits = const [],
  bool hasThumbs = false,
}) =>
    Playback(
      id: id,
      item: item,
      heading: item.title,
      subheading: '',
      audio: const [],
      subtitles: const [],
      audioId: 0,
      subtitleId: 0,
      intro: intro,
      allCredits: allCredits,
      entry: entry,
      chapters: chapters,
      hasThumbs: hasThumbs,
      quality: 0,
      version: 0,
    );

AppState _osdState({
  String mode = 'osd',
  String state = 'playing',
  String? sessionId,
  double time = 10,
  double duration = 600,
  Map<String, Object?>? meta,
  double? screensaver,
}) =>
    AppState.fromJson({
      'mode': mode,
      'screensaver': screensaver,
      'player': {
        'state': state,
        'session': sessionId,
        'time': time,
        'duration': duration,
        'meta': meta,
      },
    });

void main() {
  group('ShowPage & DetailHead', () {
    testWidgets('failed targetFull does not retry in a loop and season changes update episodes', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final ep1 = media.Item(id: 'ep1', kind: media.Kind.episode, title: 'Pilot', number: 1);
      final ep2 = media.Item(id: 'ep2', kind: media.Kind.episode, title: 'Next', number: 1);
      final fake = _ShowProvider(
        showItem: media.Item(id: 'show1', kind: media.Kind.show, title: 'Show', next: ep1),
        seasonsList: [media.Item(id: 's1', kind: media.Kind.season, title: 'Season 1', number: 1)],
        episodesBySeason: {'s1': [ep1], 's2': [ep2]},
        failTargetItem: true,
      );
      session.setProvider(fake);
      addTearDown(() => session.setProvider(null));

      await tester.pumpWidget(_wrap(const ShowPage(id: 'show1')));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      // Failing targetFull must only attempt once, not loop on every _changed().
      expect(fake.itemCalls['ep1'], 1);
      expect(fake.childrenCalls['s1'], 1);

      // Switching the sole season on reload replaces episodes with the new season.
      fake.seasonsList = [media.Item(id: 's2', kind: media.Kind.season, title: 'Season 2', number: 2)];
      fake.showItem = media.Item(id: 'show1', kind: media.Kind.show, title: 'Show', next: ep2);
      dataVersion.value++;
      await tester.pump();
      await tester.pump();

      expect(fake.childrenCalls['s2'], 1);
      expect(find.textContaining('Next'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Season buttons are evenly spaced without a Watchlist', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final ep = media.Item(id: 'ep1', kind: media.Kind.episode, title: 'Pilot', summary: 'How it starts.', number: 1);
      session.setProvider(_ShowProvider(
        showItem: media.Item(id: 'show1', kind: media.Kind.show, title: 'Show'),
        seasonsList: [media.Item(id: 's1', kind: media.Kind.season, title: 'Season 1', number: 1)],
        episodesBySeason: {'s1': [ep]},
      ));
      addTearDown(() => session.setProvider(null));

      await tester.pumpWidget(_wrap(const Season(show: 'show1', season: 's1')));
      await tester.pumpAndSettle();

      Rect button(String icon) => tester.getRect(find.byWidgetPredicate((w) => w is Button && w.icon == icon));
      final play = button('play'), check = button('check'), more = button('more');
      expect(check.left - play.right, more.left - check.right);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Season shows a watched episode\'s ratings, time left and formats in full', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(() async {
        final font = File('packages/oriel_ui/fonts/InterVariable.ttf').readAsBytesSync();
        await (FontLoader('packages/oriel_ui/Inter')..addFont(Future.value(ByteData.sublistView(font)))).load();
        // The engine announces the font afterwards, which schedules a frame.
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();

      final ep = media.Item(
        id: 'ep1',
        kind: media.Kind.episode,
        title: 'Pilot',
        season: const media.Ref('s1', number: 1),
        number: 1,
        released: '2026-10-13',
        duration: 3180000,
        position: 600000,
        plays: 1,
        ratings: const [
          media.Rating(9.1, source: media.RatingSource.rottenCertified, percent: true),
          media.Rating(8.5, source: media.RatingSource.rottenAudienceFresh, percent: true),
          media.Rating(8.4, source: media.RatingSource.imdb),
          media.Rating(7, source: media.RatingSource.tmdb, percent: true),
        ],
        versions: const [
          media.Version(
            id: 'v1',
            thumbs: false,
            resolution: '4k',
            video: media.VideoStream(range: media.Range.dv, dvProfile: 8, dvCompat: 1),
            sound: media.Sound(codec: 'truehd', channels: '7.1', atmos: true),
          ),
        ],
      );
      session.setProvider(_ShowProvider(
        showItem: media.Item(id: 'show1', kind: media.Kind.show, title: 'Show'),
        seasonsList: [media.Item(id: 's1', kind: media.Kind.season, title: 'Season 1', number: 1)],
        episodesBySeason: {'s1': [ep]},
        details: {'ep1': ep},
      ));
      addTearDown(() => session.setProvider(null));

      await tester.pumpWidget(_wrap(const Season(show: 'show1', season: 's1')));
      await tester.pumpAndSettle();

      final line = tester.renderObject<RenderParagraph>(
          find.descendant(of: find.byType(MetaLine), matching: find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains('min left'))));
      expect(line.didExceedMaxLines, isFalse);
      expect(tester.getRect(find.byType(Badges)).right, lessThanOrEqualTo(1920 - D.safeX));
      expect(find.text('Watched'), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('DetailHead ignores a disconnected down target so Down is not trapped', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      FocusEntry? home;
      FocusEntry? play;
      var showPlay = true;
      late StateSetter setLocal;

      await tester.pumpWidget(_wrap(StatefulBuilder(builder: (context, setState) {
        setLocal = setState;
        return Stack(children: [
          Positioned(right: 80, top: 64, child: DetailHead(onHome: (e) => home = e, down: () => play)),
          if (showPlay)
            Positioned(
              key: const ValueKey('play'),
              left: 100,
              top: 300,
              child: Focusable(
                onEntry: (e) => play = e,
                options: FocusOptions(label: 'Play'),
                builder: (_, _) => const SizedBox(width: 200, height: 60),
              ),
            ),
          Positioned(
            key: const ValueKey('fallback'),
            left: 100,
            top: 420,
            child: Focusable(
              options: FocusOptions(label: 'Fallback'),
              builder: (_, _) => const SizedBox(width: 200, height: 60),
            ),
          ),
        ]);
      })));
      await tester.pump();

      expect(home, isNotNull);
      expect(play, isNotNull);

      // Unmount Play so `play` holds a stale disconnected FocusEntry.
      setLocal(() => showPlay = false);
      await tester.pump();
      expect(play!.connected, isFalse);

      nav.setScope('main', fresh: true);
      nav.focusOn(home!);
      expect(nav.current.value, same(home));

      // Pressing Down from DetailHead must fall through to 'Fallback' instead of trapping on Home.
      expect(nav.move(Direction.down), isTrue);
      expect(nav.current.value?.options.label, 'Fallback');

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });
  });

  group('Strip (osd_strip.dart)', () {
    testWidgets('updates on player.current change, handles null queue, guards playingAt and clamps scroll', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final fakeProvider = _OsdProvider(_OsdPlayback((_, _) async => null));
      session.setProvider(fakeProvider);
      addTearDown(() => session.setProvider(null));
      addTearDown(() => player.setForTest(current: null, queue: null));

      final items = [
        for (var i = 1; i <= 7; i++) media.Item(id: 'ep$i', kind: media.Kind.episode, title: 'Episode $i', number: i),
      ];
      final queue = media.Queue(
        id: 'q1',
        total: 7,
        start: 0,
        shuffled: false,
        entries: [for (var i = 0; i < 7; i++) media.QueueEntry('e${i + 1}', items[i])],
      );

      // 1. Open on the last item (index 6 of 7): first must clamp to 2 (7 - 5), not 5!
      player.setForTest(current: _playback('p7', items[6], entry: 'e7'), queue: queue, source: fakeProvider);
      await tester.pumpWidget(_wrap(
        Strip(page: StripPage.queue, pages: const [StripPage.queue], onPage: (_) {}, onClose: () {}),
        scope: 'osd',
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final transform = tester.widget<Transform>(find.descendant(of: find.byType(Strip), matching: find.byType(Transform)).first);
      // With 7 cards and 5 shown, max offset is -(7 - 5) * 328 = -656.
      expect(transform.transform.storage[12], closeTo(-656.0, 0.1));

      // 2. Switch player.current while Strip stays mounted: Playing tag must move to e2 (not stay frozen on e7).
      player.setForTest(current: _playback('p2', items[1], entry: 'e2'), queue: queue, source: fakeProvider);
      await tester.pump();
      expect(find.text(t('player.playing').toUpperCase()), findsOneWidget);
      expect(find.text(t('player.nextTag').toUpperCase()), findsOneWidget);
      expect(find.text(t('player.position', {'n': 2, 'total': 7})), findsOneWidget);

      // 3. When playing entry is absent from the loaded window (playingAt == -1), index 0 must NOT get UP NEXT.
      player.setForTest(current: _playback('p99', items[0], entry: 'missing'), queue: queue, source: fakeProvider);
      await tester.pump();
      expect(find.text(t('player.nextTag').toUpperCase()), findsNothing);
      expect(find.text(t('player.position', {'n': 1, 'total': 7})), findsNothing);

      // 4. Null queue must not throw.
      player.setForTest(current: _playback('p99', items[0], entry: 'missing'), queue: null, source: fakeProvider);
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });
  });

  group('Osd (osd.dart)', () {
    testWidgets('handles reversed markers, syncs countdown fill, clears stale scrub thumb and keeps Play/Pause label steady', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      media.Frame? nextFrame = media.BytesFrame(_FakeBundle._png);
      final fakeProvider = _OsdProvider(_OsdPlayback((_, _) async => _StaticThumbs(() => nextFrame)));
      session.setProvider(fakeProvider);
      addTearDown(() {
        session.setProvider(null);
        player.setForTest(current: null, queue: null);
        appSteady.value = appState.value = AppState.fromJson(const {});
      });

      final ep = media.Item(id: 'ep1', kind: media.Kind.episode, title: 'Ep 1', duration: 600000);
      // Include a malformed reversed marker (end < start) to ensure width is clamped >= 0.
      final p = _playback(
        's1',
        ep,
        intro: const media.Marker(media.MarkerKind.intro, 50000, 30000),
        hasThumbs: true,
      );
      player.setForTest(current: p, source: fakeProvider);
      appSteady.value = appState.value = _osdState(mode: 'osd', state: 'playing', sessionId: 's1', time: 100, duration: 600);

      await tester.pumpWidget(_wrap(const Osd(), scope: 'osd'));
      await tester.pump();
      expect(tester.takeException(), isNull);

      // Countdown fill: mount prompt with introIn already at 2 of 5s -> fill must start at (5-2)/5 = 0.6.
      player.introIn.value = 2;
      player.prompt.value = Prompt.intro;
      await tester.pump();
      final fillBox = tester.widget<FractionallySizedBox>(
        find.descendant(of: find.byType(Osd), matching: find.byType(FractionallySizedBox)).first,
      );
      expect(fillBox.widthFactor, closeTo(0.6, 0.05));

      // Dismiss prompt and expand full controls.
      player.prompt.value = null;
      player.introIn.value = null;
      appSteady.value = appState.value = _osdState(mode: 'browse', state: 'playing', sessionId: 's1', time: 100, duration: 600);
      await tester.pump();
      nav.setScope('osd', fresh: true);
      appSteady.value = appState.value = _osdState(mode: 'osd', state: 'playing', sessionId: 's1', time: 100, duration: 600);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Toggle playing -> paused: Play label must stay opaque (not reset to alpha 0).
      appSteady.value = appState.value = _osdState(mode: 'osd', state: 'paused', sessionId: 's1', time: 100, duration: 600);
      await tester.pump();
      final playText = tester.widget<Text>(find.text(t('player.play')));
      expect(playText.style?.color?.a, greaterThan(0.9));

      // Scrub to populate thumb, then close OSD so target clears.
      nav.move(Direction.up);
      await tester.pump();
      nav.move(Direction.right);
      await tester.pump();
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);

      // Leave OSD (target clears) and return with no thumbs available: old thumb must be gone.
      nextFrame = null;
      appSteady.value = appState.value = _osdState(mode: 'video', state: 'paused', sessionId: 's1', time: 100, duration: 600);
      await tester.pump();
      appSteady.value = appState.value = _osdState(mode: 'osd', state: 'paused', sessionId: 's1', time: 100, duration: 600);
      await tester.pump();
      nav.setScope('osd', fresh: true);
      nav.move(Direction.up);
      await tester.pump();
      nav.move(Direction.right);
      await tester.pump();
      expect(find.byType(Image), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });
  });

  group('Session (session.dart)', () {
    test('startup keeps unexpected exception details out of the error message', () async {
      final previous = store;
      store = _MemStore({'clientId': 'test-client'});
      addTearDown(() => store = previous);
      final failed = Session(openAccount: (_) async => throw StateError('internal detail'));
      await failed.start();
      expect(failed.error, t('start.failed'));
    });

    testWidgets('a failed sign-in code request still offers direct setup', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final previous = store;
      store = _MemStore({'clientId': 'test-client'});
      session.openAccount = (_) async => _OfflineAccount();
      addTearDown(() {
        store = previous;
        session.openAccount = null;
      });
      await session.start();
      expect(session.phase, Phase.error);
      await tester.pumpWidget(DefaultAssetBundle(bundle: _FakeBundle(), child: _wrap(const Splash(child: SizedBox()))));
      expect(find.text(t('start.httpError', {'status': 503})), findsOneWidget);
      expect(find.text(t('start.failed')), findsNothing);
      final buttons = tester.widgetList<Focusable>(find.byType(Focusable));
      final direct = buttons.singleWhere((button) => button.options.label == t('start.useServer'));
      direct.options.onSelect!();
      expect(session.phase, Phase.address);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });

    test('unwraps ParallelWaitError AsyncError, guards superseded attempts, and clears state synchronously on signOut', () async {
      final prevStore = store;
      store = _MemStore({'clientId': 'test-client'});
      session.sendMediaSourceForTest = (_) async {};
      addTearDown(() {
        store = prevStore;
        session.sendMediaSourceForTest = null;
        session.setProvider(null);
      });

      const user = media.Profile(id: 'u1', name: 'Test');
      const serverChoice = media.ServerChoice(id: 'srv1', name: 'Home');
      const serverInfo = media.ServerInfo(id: 'srv1', name: 'Home', address: 'http://127.0.0.1:8096', local: true);

      // 1. ParallelWaitError with ServerError(503) formats as start.httpError.
      session.openAccount = (_) async => _SessionAccount(
            profilesList: const [user],
            serversList: const [serverChoice],
            onConnect: (_) async => _SessionProvider(
              server: serverInfo,
              onLibraries: () => Future.error(const media.ServerError(503, 'unavailable')),
            ),
          );
      await session.start();
      expect(session.phase, Phase.error);
      expect(session.error, t('start.httpError', {'status': 503}));

      // 2. Stale _useProfile attempt superseded by signOut must not overwrite state,
      // and signOut clears phase/stack/versions/revealed synchronously.
      final librariesCompleter = Completer<List<media.Library>>();
      final signOutCompleter = Completer<void>();
      session.openAccount = (_) async => _SessionAccount(
            profilesList: const [user],
            serversList: const [serverChoice],
            onConnect: (_) async => _SessionProvider(
              server: serverInfo,
              onLibraries: () => librariesCompleter.future,
            ),
            onSignOut: () => signOutCompleter.future,
          );

      final startFuture = session.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(session.phase, Phase.connecting);

      push(const SettingsRoute());
      versions.value = const {'srv1/m1': 2};
      revealed.value = 'ep1';
      final signOutFuture = session.signOut();

      // Synchronously after signOut() starts (before account.signOut() completes):
      expect(session.phase, Phase.loading);
      expect(session.hasProvider, isFalse);
      expect(root().route, isA<HomeRoute>());
      expect(stack.value.length, 1);
      expect(versions.value, isEmpty);
      expect(revealed.value, isNull);
      expect(session.user, isNull);

      // Now complete the superseded libraries() call: it must be ignored.
      librariesCompleter.complete(const [media.Library(id: 'l1', title: 'Movies', kind: media.LibraryKind.movie)]);
      await startFuture;
      expect(session.phase, Phase.loading);
      expect(session.hasProvider, isFalse);

      // Finish signOut and cancel the signIn wait loop cleanly.
      signOutCompleter.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(session.phase, Phase.signin);
      // Cancel signIn loop by starting a restored no-op or changing user.
      unawaited(session.changeUser());
      await signOutFuture;
    });

    test('loads libraries and Home while the proxy starts, and is ready once Kodi can play', () async {
      final prevStore = store;
      store = _MemStore({'clientId': 'test-client'});
      final proxy = Completer<void>();
      session.sendMediaSourceForTest = (_) => proxy.future;
      addTearDown(() {
        store = prevStore;
        session.sendMediaSourceForTest = null;
        session.setProvider(null);
      });
      final asked = <String>[];
      const user = media.Profile(id: 'u1', name: 'Test');
      media.Provider provider(_) => _SessionProvider(
            server: const media.ServerInfo(id: 'srv1', name: 'Home', address: 'http://127.0.0.1:8096', local: true),
            onLibraries: () async {
              asked.add('libraries');
              return const [];
            },
            onHome: () {
              asked.add('home');
              // Home reports its own errors when it opens.
              return Future.error(const media.ServerError(500, 'home'));
            },
          );
      session.openAccount = (_) async => _SessionAccount(
            profilesList: const [user],
            serversList: const [media.ServerChoice(id: 'srv1', name: 'Home')],
            onConnect: (id) async => provider(id),
          );
      final started = session.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(asked, unorderedEquals(['home', 'libraries']));
      expect(session.phase, Phase.connecting);
      proxy.complete();
      await started;
      expect(session.phase, Phase.ready);

      // A proxy that can't start is an error, not a library without playback.
      session.sendMediaSourceForTest = (_) => Future.error(const media.SessionMessage('no proxy'));
      await session.start();
      expect(session.phase, Phase.error);
      expect(session.error, 'no proxy');
    });
  });

  group('Home (home.dart)', () {
    testWidgets('mounts farther rows one per frame', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      resetHomeReady();
      session.setProvider(_SessionProvider(
        server: const media.ServerInfo(id: 'srv1', name: 'Home', address: 'http://127.0.0.1:8096', local: true),
        onLibraries: () async => const [],
        onHome: () async => [
          for (var r = 0; r < 8; r++)
            media.MediaRow(id: 'row$r', title: 'Row $r', type: media.Kind.movie, items: [
              for (var i = 0; i < 3; i++) media.Item(id: '$r-$i', kind: media.Kind.movie, title: 'Movie $r-$i'),
            ]),
        ],
      ));
      addTearDown(() {
        session.setProvider(null);
        resetHomeReady();
      });
      await tester.pumpWidget(DefaultAssetBundle(bundle: _FakeBundle(), child: _wrap(const Home())));
      final rows = find.byType(TileRow, skipOffstage: false);
      var before = rows.evaluate().length;
      final added = <int>[];
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final now = rows.evaluate().length;
        added.add(now - before);
        before = now;
      }
      expect(before, 8);
      // The first two come together, to fill the screen.
      expect(added.where((n) => n > 0), [2, 1, 1, 1, 1, 1, 1]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });
  });

  group('OrielApp (app.dart)', () {
    testWidgets('adopt waits until preconditions pass, Screensaver paints above Exit dialog, and dispose detaches keys', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final prevStore = store;
      store = _MemStore({'clientId': 'test-client'});
      session.sendMediaSourceForTest = (_) async {};
      final adoptedIds = <String>[];
      const user = media.Profile(id: 'u1', name: 'Test');
      const serverChoice = media.ServerChoice(id: 'srv1', name: 'Home');
      const serverInfo = media.ServerInfo(id: 'srv1', name: 'Home', address: 'http://127.0.0.1:8096', local: true);
      final prov = _SessionProvider(
        server: serverInfo,
        onLibraries: () async => const [],
        onItem: (id) async {
          adoptedIds.add(id);
          return media.Item(
            id: id,
            kind: media.Kind.movie,
            title: 'Movie',
            versions: const [media.Version(id: 'v1', duration: 600000, thumbs: false)],
          );
        },
      );
      session.openAccount = (_) async => _SessionAccount(
            profilesList: const [user],
            serversList: const [serverChoice],
            onConnect: (_) async => prov,
          );
      addTearDown(() {
        store = prevStore;
        session.sendMediaSourceForTest = null;
        exitAsked.value = false;
        player.setForTest(current: null, queue: null);
        session.setProvider(null);
        appSteady.value = appState.value = AppState.fromJson(const {});
      });

      // Start with idle player + session id (precondition not yet met).
      appSteady.value = appState.value = _osdState(mode: 'browse', state: 'idle', sessionId: 'adopt-1', screensaver: 0.01);

      await tester.pumpWidget(DefaultAssetBundle(bundle: _FakeBundle(), child: const OrielApp()));
      await tester.pump();
      await tester.pump();
      expect(session.phase, Phase.ready);
      expect(adoptedIds, isEmpty);

      // Now Kodi reports playing with meta for the same session id: _adopt must NOT have latched early!
      appSteady.value = appState.value = _osdState(
        mode: 'browse',
        state: 'playing',
        sessionId: 'adopt-1',
        meta: const {'id': 'movie-1'},
        screensaver: 0.01,
      );
      await tester.pump();
      await tester.pump();
      expect(adoptedIds, ['movie-1']);

      // Open Exit dialog and let the screensaver fire: Screensaver must be a sibling AFTER Overlay,
      // not underneath Exit's OverlayPortal.
      exitAsked.value = true;
      await tester.pump();
      expect(find.byType(OrielDialog), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byType(Screensaver), findsOneWidget);

      final saverOverlayAncestor = find.ancestor(of: find.byType(Screensaver), matching: find.byType(Overlay));
      expect(saverOverlayAncestor, findsNothing);

      // Disposing OrielApp must detach bridge.onKey cleanly.
      expect(bridge.onKey, isNotNull);
      await tester.pumpWidget(const SizedBox());
      expect(bridge.onKey, isNull);
      bridge.close();
      await tester.pump(const Duration(seconds: 11));
    });
  });

  group('Fonts (fonts.dart)', () {
    test('invalid script name does not throw, failed face load stays out of extraFonts, and version change aborts load', () async {
      final stop = watchFonts();
      addTearDown(stop);
      loadFontsAsked({});

      // Invalid Unicode script name mixed with a valid one must not throw FormatException.
      appSteady.value = appState.value = AppState.fromJson({
        'fonts': {'status': 'missing', 'scripts': ['NotARealScript]', 'Han']},
      });
      expect(needTextFonts('漢字'), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(fontsOffered, isTrue);

      // Missing font file must not mark face loaded or add it to extraFonts.
      final tmp = await Directory.systemTemp.createTemp('oriel-fonts-test-');
      fontsDirOverride = tmp.path;
      addTearDown(() {
        fontsDirOverride = null;
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      File('${tmp.path}/faces.json').writeAsStringSync(
        '{"faces":[{"name":"BrokenFace","files":["missing.ttf"],"ranges":[[20000,20010]]}]}',
      );

      appSteady.value = appState.value = AppState.fromJson({
        'fonts': {'status': 'installed', 'version': 'v-broken', 'scripts': <String>[]},
      });
      needTextFonts(String.fromCharCode(20005));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(extraFonts.value, isNot(contains('BrokenFace')));

      // Switching version clears faces and does not throw.
      appSteady.value = appState.value = AppState.fromJson({
        'fonts': {'status': 'missing', 'version': null, 'scripts': <String>[]},
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(extraFonts.value, isEmpty);
    });
  });
}
