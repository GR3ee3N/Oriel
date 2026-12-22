import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart' as media;
import 'package:oriel_ui/src/actions.dart';
import 'package:oriel_ui/src/data.dart';
import 'package:oriel_ui/src/format.dart';
import 'package:oriel_ui/src/i18n.dart';
import 'package:oriel_ui/src/nav.dart';
import 'package:oriel_ui/src/prefs.dart';
import 'package:oriel_ui/src/router.dart';
import 'package:oriel_ui/src/screens/address.dart';
import 'package:oriel_ui/src/screens/library.dart';
import 'package:oriel_ui/src/screens/lists.dart';
import 'package:oriel_ui/src/screens/screensaver.dart';
import 'package:oriel_ui/src/screens/search.dart';
import 'package:oriel_ui/src/screens/signin.dart';
import 'package:oriel_ui/src/screens/splash.dart';
import 'package:oriel_ui/src/screens/users.dart';
import 'package:oriel_ui/src/session.dart';
import 'package:oriel_ui/src/spoilers.dart';
import 'package:oriel_ui/src/theme.dart';
import 'package:oriel_ui/src/widgets/controls.dart';
import 'package:oriel_ui/src/widgets/info.dart';
import 'package:oriel_ui/src/widgets/item_actions.dart';
import 'package:oriel_ui/src/widgets/load.dart';
import 'package:oriel_ui/src/widgets/people.dart';
import 'package:oriel_ui/src/widgets/rail.dart';
import 'package:oriel_ui/src/widgets/row.dart';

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

class _StubProvider extends Fake implements media.Provider {
  _StubProvider({this.onSearch, this.watchlist, this.onHome, this.onLibraryRows});
  final Future<List<media.MediaRow>> Function(String q)? onSearch;
  final Future<List<media.MediaRow>> Function()? onHome;
  final Future<List<media.MediaRow>> Function(String section)? onLibraryRows;

  @override
  final media.Watchlist? watchlist;

  @override
  media.ServerInfo get server => const media.ServerInfo(id: 'srv1', name: 'Home', address: 'http://127.0.0.1:8096', local: true);

  @override
  media.Features get features => const media.Features(savedTracks: false, hdrFilter: false, collections: false);

  @override
  media.ImageSource? image(media.ArtRef ref, int w, int h, {bool blur = false, bool logo = false}) => null;

  @override
  Future<List<media.MediaRow>> search(String query) => onSearch?.call(query) ?? Future.value(const []);

  @override
  Future<List<media.MediaRow>> home() => onHome?.call() ?? Future.value(const []);

  @override
  Future<List<media.MediaRow>> libraryRows(String section) => onLibraryRows?.call(section) ?? Future.value(const []);

  @override
  Future<media.Paged<media.Item>> titles(String section, media.TitleQuery query, [media.PageRange? page]) async => const media.Paged(0, []);

  @override
  Future<media.Paged<media.Item>> collections(String section, [media.PageRange? page]) async => const media.Paged(0, []);

  @override
  Future<media.Item?> item(String id) async => null;

  @override
  Future<List<media.Item>> children(String id) async => const [];

  @override
  Future<void> setWatched(String id, bool watched) async {}
}

class _ShowWaitProvider extends _StubProvider {
  _ShowWaitProvider(this._future);
  final Future<media.Item?> _future;

  @override
  Future<media.Item?> item(String id) => _future;
}

class _StubWatchlist extends Fake implements media.Watchlist {
  _StubWatchlist({this.onSet, this.onItems, this.onCopies, this.onDetails});
  final Future<void> Function(String guid, bool on)? onSet;
  final Future<List<media.Item>> Function()? onItems;
  final Future<Map<String, media.Item>> Function(List<String> guids)? onCopies;
  final Future<media.Item?> Function(String guid)? onDetails;

  @override
  String get service => 'the list service';

  @override
  final version = media.Signal(0);

  @override
  bool accepts(String? guid) => guid != null && guid.isNotEmpty;

  @override
  Future<bool> has(String? guid) async => false;

  @override
  Future<void> set(String guid, bool on) => onSet?.call(guid, on) ?? Future.value();

  @override
  Future<List<media.Item>> items() => onItems?.call() ?? Future.value(const []);

  @override
  Future<Map<String, media.Item>> copies(List<String> guids) => onCopies?.call(guids) ?? Future.value(const {});

  @override
  Future<media.Item?> details(String guid) => onDetails?.call(guid) ?? Future.value(null);
}

class _StubAddress extends Fake implements media.AddressStep {
  _StubAddress(this._stream);
  final Stream<media.FoundServer> _stream;

  @override
  bool known() => false;

  @override
  bool get optional => false;

  @override
  Future<void> clear() async {}

  @override
  Stream<media.FoundServer> find() => _stream;
}

class _StubPassword extends Fake implements media.PasswordStep {
  _StubPassword(this._users);
  final Future<List<media.Profile>> Function() _users;

  @override
  Future<List<media.Profile>> users() => _users();
}

class _StubAccount extends Fake implements media.Account {
  _StubAccount({this.address, this.password, this.onPick, this.profilesList = const []});

  @override
  final media.AddressStep? address;

  @override
  final media.PasswordStep? password;

  @override
  media.ServerProfilesStep? get serverProfiles => null;

  final Future<media.Profile> Function(media.Profile user, String? pin)? onPick;
  final List<media.Profile> profilesList;

  @override
  bool get addsProfiles => false;

  @override
  Future<bool> restore() async => profilesList.isNotEmpty;

  @override
  Future<List<media.Profile>> profiles() async => profilesList;

  @override
  String? lastProfile() => profilesList.firstOrNull?.id;

  @override
  Future<media.Profile?> resume(bool auto) async => null;

  @override
  Future<media.Profile> pick(media.Profile user, [String? pin]) => onPick?.call(user, pin) ?? Future.value(user);

  @override
  Future<void> signIn(void Function(media.SignInCode) onCode, media.Cancel cancel) async {
    onCode(const media.SignInCode(code: 'ABCD', title: 'Sign in', hint: 'Hint'));
    await cancel.whenCancelled;
  }

  @override
  void dispose() {}
}

class _FakeBundle extends CachingAssetBundle {
  static final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  );

  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(_png);
}

Widget _wrap(Widget child, {String scope = 'main'}) => DefaultAssetBundle(
      bundle: _FakeBundle(),
      child: Directionality(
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
      ),
    );

void main() {
  late Store prevStore;
  setUp(() {
    prevStore = store;
    store = _MemStore({'clientId': 'c1'});
  });
  tearDown(() => store = prevStore);

  group('format, prefs, spoilers, actions & Load', () {
    test('duration avoids 0 min for short clips, clock guards NaN/Infinity, and poster tileSubtitle keeps duration', () {
      expect(duration(20000), '1 min');
      expect(duration(0), '');
      expect(duration(-5000), '');
      expect(clock(double.nan), '0:00');
      expect(clock(double.infinity), '0:00');
      expect(clock(double.negativeInfinity), '0:00');
      final movie = media.Item(id: 'm1', kind: media.Kind.movie, title: 'Film', year: 2003, duration: 108 * 60000);
      expect(tileSubtitle(movie), '2003 · 1 h 48 min');
    });

    test('prefs.load bumps spoilerVersion and ignores malformed JSON values', () {
      final before = prefs.spoilerVersion.value;
      prefs.load({
        'libraries': 'not-a-map',
        'hideUnwatched': {'u1': true, 'bad': 42, 7: true},
      });
      expect(prefs.spoilerVersion.value, before + 1);
      expect(prefs.hidesUnwatched('u1'), isTrue);
      expect(prefs.hidesUnwatched('bad'), isFalse);
      prefs.load({});
    });

    test('spoilers cleans episodeTitle and trims episodeHeading when number is null', () {
      session.user = const media.Profile(id: 'u-spoil', name: 'Test');
      prefs.setHidesUnwatched('u-spoil', false);
      addTearDown(() {
        prefs.setHidesUnwatched('u-spoil', false);
        session.user = null;
      });
      final ep = media.Item(id: 'e1', kind: media.Kind.episode, title: '  Pilot\u200B  Title  ');
      expect(episodeTitle(ep), 'Pilot Title');
      prefs.setHidesUnwatched('u-spoil', true);
      expect(episodeHeading(ep), 'Episode');
    });

    test('open ignores season/episode without show, Load.reload and Starter guard dispose', () async {
      tab(const HomeRoute());
      open(media.Item(id: 's1', kind: media.Kind.season, title: 'Season 1'));
      open(media.Item(id: 'e1', kind: media.Kind.episode, title: 'Ep 1'));
      expect(stack.value.length, 1);

      var calls = 0;
      final load = Load<int>(() async => ++calls, reload: false);
      await Future<void>.delayed(Duration.zero);
      load.dispose();
      await load.reload();
      expect(calls, 1);

      final completer = Completer<media.Item?>();
      session.setProvider(_ShowWaitProvider(completer.future));
      addTearDown(() => session.setProvider(null));
      final starter = Starter();
      starter.start(media.Item(id: 'sh1', kind: media.Kind.show, title: 'Show'));
      starter.dispose();
      completer.complete(null);
      await Future<void>.delayed(Duration.zero);
    });
  });

  group('Screens & widgets edge cases', () {
    testWidgets('Search ranks unknown types after known ones and resets searching on clear', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final fake = _StubProvider(onSearch: (q) async => [
            media.MediaRow(id: 'r1', title: 'Other', type: media.Kind.playlist, items: [media.Item(id: 'p1', kind: media.Kind.playlist, title: 'P')]),
            media.MediaRow(id: 'r2', title: 'Movies', type: media.Kind.movie, items: [media.Item(id: 'm1', kind: media.Kind.movie, title: 'M')]),
          ]);
      session.setProvider(fake);
      addTearDown(() => session.setProvider(null));

      await tester.pumpWidget(_wrap(const Search()));
      await tester.pump();
      nav.setScope('main', fresh: true);
      nav.select(); // 'a' is autofocused
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();

      final titles = tester.widgetList<TileRow>(find.byType(TileRow)).map((r) => r.title).toList();
      expect(titles, [t('search.movies'), 'Other']);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 350));
    });

    testWidgets('the PIN pad shows the lockout message from the account', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const user = media.Profile(id: 'u1', name: 'Test', protected: true);
      final locked = t('start.pinLocked', {'user': user.name});
      final previous = session.openAccount;
      session.openAccount = (_) async => _StubAccount(
            profilesList: const [user],
            onPick: (_, _) => Future.error(media.SessionMessage(locked)),
          );
      addTearDown(() {
        session
          ..openAccount = previous
          ..users = []
          ..lastUser = null;
      });

      await session.start();
      await tester.pumpWidget(_wrap(const Users()));
      await tester.pump();
      nav.setScope('main', fresh: true);
      for (var i = 0; i < 4; i++) {
        nav.select();
        await tester.pump();
      }
      await tester.pump();
      expect(find.text(locked), findsOneWidget);
      expect(find.text(t('start.pinFailed')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('Users rebuilds on session changes and cancelling PinPad ignores in-flight pickUser', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final pickCompleter = Completer<media.Profile>();
      const alice = media.Profile(id: 'u1', name: 'Alice', protected: true);
      const bob = media.Profile(id: 'u2', name: 'Bob');
      session.openAccount = (_) async => _StubAccount(
            profilesList: const [alice, bob],
            onPick: (_, _) => pickCompleter.future,
          );
      addTearDown(() {
        session
          ..users = []
          ..lastUser = null
          ..changed();
      });

      unawaited(session.start());
      await tester.pump();
      await tester.pump();
      expect(session.phase, Phase.users);

      await tester.pumpWidget(_wrap(const Users()));
      await tester.pump();
      expect(find.text('Alice'), findsOneWidget);

      // Updating session.users must rebuild const Users().
      session
        ..users = const [alice, media.Profile(id: 'u3', name: 'Carol')]
        ..changed();
      await tester.pump();
      expect(find.text('Carol'), findsOneWidget);

      // Open Alice's PIN pad, enter 4 digits, then cancel while pick() is still in flight.
      nav.setScope('main', fresh: true);
      nav.select();
      await tester.pump();
      expect(find.byType(PinPad), findsOneWidget);
      for (var i = 0; i < 4; i++) {
        nav.select(); // '1' is autofocused
        await tester.pump();
      }
      // Back cancels PinPad.
      nav.back();
      await tester.pump();
      expect(find.byType(PinPad), findsNothing);

      // Rejecting the cancelled pick must NOT display an error on the picker.
      pickCompleter.completeError(const media.ServerError(401, 'wrong'));
      await tester.pump();
      expect(find.text(t('start.pinWrong')), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('SignIn shows Other user on passwordUsers() error and Address handles empty addresses & stream errors', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      addTearDown(() {
        session
          ..canUsePassword = false
          ..code = null
          ..changed();
      });

      // 1. SignIn with failing passwordUsers() still displays Other user.
      session.openAccount = (_) async => _StubAccount(password: _StubPassword(() => Future.error(StateError('fail'))));
      unawaited(session.start());
      await tester.pump();
      await tester.pump();

      await tester.pumpWidget(_wrap(const SignIn()));
      await tester.pump();
      await tester.pump();
      expect(find.text(t('start.otherUser')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      // 2. Address with stream error and a FoundServer having empty addresses must not throw.
      final ctrl = StreamController<media.FoundServer>();
      session.openAccount = (_) async => _StubAccount(address: _StubAddress(ctrl.stream));
      unawaited(session.start());
      await tester.pump();
      await tester.pump();

      await tester.pumpWidget(_wrap(const Address()));
      await tester.pump();
      ctrl.addError(StateError('udp fail'));
      ctrl.add(const media.FoundServer(id: 'srv1', name: 'LocalBox', addresses: []));
      await tester.pump();
      await tester.pump();
      expect(find.text('LocalBox'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      unawaited(ctrl.close());
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('a pending or failed Watchlist lookup does not mean the server has no titles', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final copies = Completer<Map<String, media.Item>>();
      final wl = _StubWatchlist(
        onItems: () async => [media.Item(id: '1', guid: 'movie-1', kind: media.Kind.movie, title: 'Dune')],
        onCopies: (_) => copies.future,
      );
      final previous = session.serverName;
      session.serverName = 'Home';
      session.setProvider(_StubProvider(watchlist: wl));
      addTearDown(() {
        session.serverName = previous;
        session.setProvider(null);
      });

      await tester.pumpWidget(_wrap(const WatchlistPage()));
      await tester.pumpAndSettle();
      final show = tester.widgetList<Chip>(find.byType(Chip)).singleWhere((c) => c.label == t('library.show'));
      show.onSelect();
      await tester.pumpAndSettle();
      expect(find.text(t('watchlist.checking')), findsOneWidget);
      expect(find.text(t('watchlist.emptyLocal')), findsNothing);

      final button = find.text(t('watchlist.showAll'));
      final position = tester.getCenter(button);
      copies.completeError(const media.Offline('offline'));
      await tester.pumpAndSettle();
      expect(find.text(t('watchlist.checkFailed')), findsOneWidget);
      expect(tester.getCenter(button), position);
      expect(find.text(t('watchlist.emptyLocal')), findsNothing);
      final all = tester.widgetList<Button>(find.byType(Button)).singleWhere((b) => b.label == t('watchlist.showAll'));
      all.onSelect();
      await tester.pumpAndSettle();
      expect(find.text('Dune'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 350));
    });

    testWidgets('WatchlistPage updates Grid when copies arrive, shows Retry on failure, and Remote has no duplicate title', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var shouldFail = true;
      final dune = media.Item(id: 'w1', guid: 'plex://movie/1', kind: media.Kind.movie, title: 'Dune');
      final wl = _StubWatchlist(
        onItems: () async {
          if (shouldFail) throw StateError('offline');
          return [dune];
        },
        onCopies: (_) async => const {},
        onDetails: (_) async => null,
      );
      session.setProvider(_StubProvider(watchlist: wl));
      addTearDown(() => session.setProvider(null));

      // WatchlistPage failure offers a Retry button.
      await tester.pumpWidget(_wrap(const WatchlistPage()));
      await tester.pump();
      await tester.pump();
      expect(find.text(t('action.retry')), findsOneWidget);

      // Retrying succeeds and loads Dune.
      shouldFail = false;
      nav.setScope('main', fresh: true);
      nav.select();
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.text('Dune'), findsWidgets);

      // Remote with details == null must render title only once (no duplicate overlapping text).
      await tester.pumpWidget(_wrap(const Remote(guid: 'plex://movie/1', title: 'Dune')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Dune'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 350));
    });

    testWidgets('Library Recommended error offers Retry, Splash cancels timer and Screensaver guards dispose', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final picsCompleter = Completer<List<media.MediaRow>>();
      session.setProvider(_StubProvider(
        onHome: () => picsCompleter.future,
        onLibraryRows: (_) => Future.error(StateError('down')),
      ));
      addTearDown(() => session.setProvider(null));

      // Library Recommended error shows Retry button.
      final key = '${session.user?.id}/${session.serverId}/sec1';
      prefs.saveLibraryState(key, const LibraryState(view: LibraryView.recommended));
      await tester.pumpWidget(_wrap(const LibraryPage(section: 'sec1', title: 'Movies', type: media.LibraryKind.movie)));
      await tester.pump();
      await tester.pump();
      expect(find.text(t('action.retry')), findsOneWidget);

      // Screensaver disposed while _pictures() is in flight does not throw when it resolves.
      await tester.pumpWidget(_wrap(const Screensaver()));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      picsCompleter.complete(const []);
      await tester.pump();
      expect(tester.takeException(), isNull);

      // Splash cancels 5s timer as soon as homeReady turns true.
      resetHomeReady();
      tab(const HomeRoute());
      session
        ..phase = Phase.ready
        ..changed();
      await tester.pumpWidget(_wrap(const Splash(child: SizedBox.expand())));
      await tester.pump();
      markHomeReady();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      // Unmount immediately: if the 5s timer were still pending, testWidgets would fail!
      await tester.pumpWidget(const SizedBox());
      resetHomeReady();
    });

    testWidgets('Avatar and People handle emoji initials and People clamps col when shrinking', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      session.setProvider(_StubProvider());
      addTearDown(() => session.setProvider(null));

      await tester.pumpWidget(_wrap(const Avatar(name: '🎬 Test')));
      await tester.pump();
      expect(find.text('🎬'), findsOneWidget);

      var people = [for (var i = 0; i < 8; i++) media.Person(id: 'p$i', name: '🎬 Person $i')];
      late StateSetter setLocal;
      await tester.pumpWidget(_wrap(StatefulBuilder(builder: (_, setState) {
        setLocal = setState;
        return People(title: 'Cast', people: people, group: 'cast', onSelect: (_) {});
      })));
      await tester.pump();
      expect(find.text('🎬'), findsWidgets);

      nav.setScope('main', fresh: true);
      for (var i = 0; i < 7; i++) {
        nav.move(Direction.right);
        await tester.pump();
      }
      setLocal(() => people = people.take(2).toList());
      await tester.pump();
      expect(find.text('🎬 Person 0'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 350));
    });

    testWidgets('Info and MetaLine do not overflow with very long episode titles', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final ep = media.Item(
        id: 'e1',
        kind: media.Kind.episode,
        title: 'A Very Long Episode Title That Would Normally Cause A RenderFlex Horizontal Overflow Inside The Info Header Bar On Narrower Containers',
        number: 12,
        season: const media.Ref('s1', title: 'Season 1', number: 1),
        duration: 3600000,
        position: 600000,
      );
      await tester.pumpWidget(_wrap(SizedBox(
        width: 700,
        child: Info(
          item: ep,
          meta: metaFor(ep),
          badges: const ['4K', 'Dolby Vision P8.1', 'TrueHD Atmos 7.1'],
        ),
      )));
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 350));
    });

    testWidgets('TileRow placeholder Select does not crash and Rail guards hasProvider', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(_wrap(TileRow(items: null, group: 'row', autofocus: true, onSelect: (_) {})));
      await tester.pump();
      nav.setScope('main', fresh: true);
      nav.select();
      await tester.pump();
      expect(tester.takeException(), isNull);

      session.setProvider(null);
      await tester.pumpWidget(_wrap(const Rail()));
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 350));
    });

    testWidgets('the account menu replaces the rail destinations and gives focus back', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      session
        ..user = const media.Profile(id: 'u', name: 'Test')
        ..serverName = 'Den'
        ..serverId = 's0'
        ..multiUser = true
        ..servers = [
          const media.ServerChoice(id: 's0', name: 'Den'),
          for (var i = 1; i < 14; i++) media.ServerChoice(id: 's$i', name: 'Server $i', owner: 'Alex'),
        ];
      addTearDown(() => session
        ..user = null
        ..serverName = null
        ..serverId = null
        ..multiUser = false
        ..servers = []);

      await tester.pumpWidget(_wrap(const Rail()));
      await tester.pump();
      final scope = '${nav.activeScope.value}-rail';
      nav.setScope(scope, fresh: true);
      await tester.pumpAndSettle();
      String? focus() => nav.current.value?.options.label;
      Future<void> openMenu() async {
        for (var i = 0; i < 9 && focus() != 'Test'; i++) {
          nav.move(Direction.up);
        }
        nav.select();
        await tester.pumpAndSettle();
      }

      await openMenu();
      expect(focus(), t('nav.switchUser'));
      expect(find.text(t('nav.search')), findsNothing);
      nav.move(Direction.down);
      expect(focus(), 'Den');
      for (var i = 0; i < 13; i++) {
        nav.move(Direction.down);
        await tester.pumpAndSettle();
      }
      expect(focus(), 'Server 13');
      expect(nav.current.value!.rect!.bottom, lessThanOrEqualTo(1080));

      for (final close in [() => nav.back(), () => nav.move(Direction.left)]) {
        close();
        await tester.pumpAndSettle();
        expect(focus(), 'Test');
        expect(find.text(t('nav.search')), findsOneWidget);
        await openMenu();
      }

      session.multiUser = false;
      nav.back();
      await tester.pumpAndSettle();
      await openMenu();
      expect(focus(), 'Den');
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 350));
      nav.setScope('main', fresh: true);
    });

    testWidgets('WatchlistButton ignores stale toggle completion after item changes', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final toggleCompleter = Completer<void>();
      final wl = _StubWatchlist(onSet: (_, _) => toggleCompleter.future);
      session.setProvider(_StubProvider(watchlist: wl));
      addTearDown(() => session.setProvider(null));

      var item = media.Item(id: 'm1', guid: 'g1', kind: media.Kind.movie, title: 'One');
      late StateSetter setLocal;
      await tester.pumpWidget(_wrap(StatefulBuilder(builder: (_, setState) {
        setLocal = setState;
        return WatchlistButton(item: item);
      })));
      await tester.pump();
      nav.setScope('main', fresh: true);
      nav.select();
      await tester.pump();

      setLocal(() => item = media.Item(id: 'm2', guid: 'g2', kind: media.Kind.movie, title: 'Two'));
      await tester.pump();

      toggleCompleter.complete();
      await tester.pump();

      expect(find.text(t('action.watchlistAdd')), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 350));
    });
  });
}
