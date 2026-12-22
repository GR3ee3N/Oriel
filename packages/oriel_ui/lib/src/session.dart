// Sign-in, profile selection and server connection. Startup uses the saved
// sign-in or shows a code to enter on another device. An account with
// several profiles opens the picker unless automatic sign-in or a restart
// within the same app run restores the last profile.
//
// Server preference: the profile's last choice, the account's own servers,
// then the account service's order. Unreachable servers fall through to the
// next available server. Explicit server choices in the account menu,
// Settings or error screen fail without falling back to another server.

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'actions.dart';
import 'config.dart';
import 'data.dart';
import 'fonts.dart';
import 'i18n.dart';
import 'prefs.dart';
import 'router.dart';
import 'spoilers.dart';

enum Phase { loading, address, signin, users, connecting, ready, error }

String uuid() {
  final r = Random.secure();
  final b = List.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

Object _unwrapError(Object e) {
  if (e is! ParallelWaitError) return e;
  return switch (e.errors) {
    (final AsyncError? a, final AsyncError? b) => a?.error ?? b?.error ?? e,
    (final AsyncError? a, final AsyncError? b, final AsyncError? c) => a?.error ?? b?.error ?? c?.error ?? e,
    final List<AsyncError?> list => list.nonNulls.firstOrNull?.error ?? e,
    _ => e,
  };
}

class Session with ChangeNotifier {
  Session({this.openAccount, this.sendMediaSourceForTest});

  /// Factory used by [start] to open the app's account; falls back to [appConfig].
  AccountFactory? openAccount;

  /// Override for tests to avoid requiring a connected add-on socket.
  Future<void> Function(MediaSource source)? sendMediaSourceForTest;

  Phase phase = Phase.loading;

  /// The code the sign-in screen shows.
  SignInCode? code;

  /// Profiles in the picker.
  List<Profile> users = [];
  Profile? user;

  /// Available servers and the selected server id.
  List<ServerChoice> servers = [];
  String? serverId;

  /// Several profiles are available; enables automatic sign-in settings.
  bool multiUser = false;

  /// The picker can add a profile by signing in another person.
  bool canAddUser = false;

  /// Sign-in also takes a user name and password.
  bool canUsePassword = false;

  /// Online sign-in can switch to a direct server address.
  bool get canChooseServer => _account?.address != null && _account!.address!.optional && !_account!.address!.known();

  /// Direct server sign-in can go back to pick a different server or switch to
  /// online sign-in.
  bool get canChangeServer => _account?.address != null && _account!.address!.optional && _account!.address!.known() && !hasProvider && users.isEmpty;

  /// The server address screen can return to online code sign-in.
  bool get canReturnToSignIn => _account?.address?.optional == true;

  /// Last profile id, for initial focus in the picker.
  String? lastUser;

  /// Counts profiles picked in the picker; each pick starts Home at its first row.
  int picks = 0;
  String? serverName;
  String? serverAddress;

  /// Server name shown while connecting.
  String? connectingTo;

  /// Movie and show libraries listed in the navigation rail.
  List<Library> libraries = [];

  /// Number of video playlists; the rail lists Playlists only when there are some.
  int playlists = 0;
  String? error;

  Account? _account;
  Provider? _provider;
  MediaSource? _mediaSource;

  /// Profile retained for server switching, including during connection.
  Profile? _who;

  /// Retry action for the failed sign-in or connection step.
  Future<void> Function()? _again;
  Cancel? _signin;
  int _attempt = 0;

  /// Valid only while the session has a connected server.
  Provider get provider => _provider ?? (throw StateError('no server'));

  bool get hasProvider => _provider != null;

  void setProvider(Provider? p) => _provider = p;

  /// Drop cached replies from the server, if one is connected.
  void invalidate() => _provider?.invalidate();

  void changed() => notifyListeners();

  void configure(AccountFactory factory) => openAccount = factory;

  Future<void> _sendMediaSource(MediaSource source) async {
    final override = sendMediaSourceForTest;
    if (override != null) return override(source);
    await bridge.call('media-source', {'base': source.base, 'headers': source.headers});
  }

  /// Show the failure as a sentence; the raw error goes to the log. Errors
  /// thrown with t() text are already sentences.
  void _fail(Object e) {
    log('session: $e');
    phase = Phase.error;
    error = switch (e) {
      SessionMessage(:final message) => message,
      ServerError(:final status) => t('start.httpError', {'status': status}),
      Offline() => t('start.offline'),
      _ => '$e',
    };
    changed();
  }

  Future<void> start() async {
    final attempt = ++_attempt;
    _signin?.cancel();
    _again = start;
    phase = Phase.loading;
    error = null;
    changed();
    try {
      final saved = await store.load();
      if (attempt != _attempt) return;
      prefs.load(saved);
      bridge.send('debug-log', {'on': prefs.debugLog});
      loadFontsAsked(saved);
      var clientId = saved['clientId'] as String?;
      if (clientId == null) {
        clientId = uuid();
        await store.save({'clientId': clientId});
        if (attempt != _attempt) return;
      }
      final factory = openAccount ?? (id) => appConfig.openAccount(id, appConfig);
      final a = await factory(clientId);
      if (attempt != _attempt) {
        a.dispose();
        return;
      }
      _account?.dispose();
      _account = a;
      canAddUser = a.addsProfiles;
      canUsePassword = a.password != null;
      if (a.address != null && !a.address!.optional && !a.address!.known()) {
        phase = Phase.address;
        changed();
        return;
      }
      if (!await a.restore()) {
        if (attempt != _attempt) return;
        return await signIn();
      }
      if (attempt != _attempt) return;
      await _afterSignIn(a, attempt);
    } catch (e) {
      if (attempt == _attempt) _fail(_unwrapError(e));
    }
  }

  Future<void> _afterSignIn(Account a, int attempt) async {
    canAddUser = a.addsProfiles;
    canUsePassword = a.password != null;
    multiUser = false;
    final found = await a.profiles();
    if (attempt != _attempt) return;
    if (found.isEmpty) {
      final accountUser = await a.useAccount();
      if (attempt != _attempt) return;
      return _useProfile(accountUser);
    }
    multiUser = found.length > 1;
    lastUser = a.lastProfile();
    // Automatic sign-in reuses the last profile without asking for a PIN.
    final resumed = await a.resume(found.length == 1 || prefs.autoSignIn);
    if (attempt != _attempt) return;
    if (resumed != null) return _useProfile(resumed);
    phase = Phase.users;
    users = found;
    changed();
  }

  /// Wait for the user to enter a sign-in code, renewing expired codes.
  Future<void> signIn() async {
    _signin?.cancel();
    final cancel = _signin = Cancel();
    final attempt = ++_attempt;
    final a = _account!;
    canAddUser = a.addsProfiles;
    canUsePassword = a.password != null;
    try {
      await a.signIn((signInCode) {
        if (cancel.cancelled || attempt != _attempt) return;
        phase = Phase.signin;
        code = signInCode;
        changed();
      }, cancel);
      if (!cancel.cancelled && attempt == _attempt) await _afterSignIn(a, attempt);
    } catch (e) {
      if (!cancel.cancelled && attempt == _attempt) _fail(_unwrapError(e));
    }
  }

  /// Open the direct server address screen instead of online code sign-in.
  void openAddress() {
    _signin?.cancel();
    _attempt++;
    code = null;
    error = null;
    phase = Phase.address;
    changed();
  }

  /// Clear any saved direct server and return to online code sign-in.
  Future<void> useOnlineSignIn() async {
    final addr = _account?.address;
    if (addr == null || !addr.optional) return;
    await addr.clear();
    unawaited(signIn());
  }

  /// Keep the server the user typed, then sign in to it. Throws a sentence
  /// for the address screen when nothing answers there.
  Future<void> setAddress(String text) async {
    await _account!.address!.set(text);
    unawaited(signIn());
  }

  /// Keep a server found on the network, then sign in to it. Throws a
  /// sentence for the address screen when it doesn't answer.
  Future<void> setFoundServer(FoundServer server) async {
    await _account!.address!.choose(server);
    unawaited(signIn());
  }

  /// Servers on the box's network, each as it answers one search.
  Stream<FoundServer> findServers() => _account?.address?.find() ?? const Stream.empty();

  /// Users the server lists on its sign-in screen.
  Future<List<Profile>> passwordUsers() => _account?.password?.users() ?? Future.value(const []);

  /// Sign in with a user name and password in place of the code. A wrong
  /// name or password throws ServerError for the sign-in screen to display.
  Future<void> signInWithPassword(String name, String password) async {
    final a = _account!;
    await a.password!.signIn(name, password);
    _signin?.cancel();
    final attempt = ++_attempt;
    try {
      await _afterSignIn(a, attempt);
    } catch (e) {
      if (attempt == _attempt) _fail(_unwrapError(e));
    }
  }

  /// Sign in another person beside the saved profiles.
  Future<void> addUser() => signIn();

  /// A wrong PIN throws ServerError for the picker to display.
  Future<void> pickUser(Profile profile, [String? pin, Cancel? cancel]) async {
    final picked = await _account!.pick(profile, pin);
    if (cancel?.cancelled == true) return;
    lastUser = picked.id;
    picks += 1;
    // Return to Home because library access differs between profiles.
    tab(const HomeRoute());
    await _useProfile(picked);
  }

  Future<void> changeUser() async {
    final attempt = ++_attempt;
    _signin?.cancel();
    try {
      final found = await _account!.profiles();
      if (attempt != _attempt) return;
      users = found;
      phase = Phase.users;
      changed();
    } catch (e) {
      if (attempt == _attempt) _fail(_unwrapError(e));
    }
  }

  /// Forget the sign-in and its profile, then show a new sign-in code.
  Future<void> signOut() async {
    final attempt = ++_attempt;
    _signin?.cancel();
    _mediaSource?.sendToProxy = null;
    _mediaSource = null;
    _provider = null;
    _who = null;
    lastSeason.clear();
    versions.value = const {};
    revealed.value = null;
    resetHomeReady();
    tab(const HomeRoute());
    phase = Phase.loading;
    code = null;
    users = [];
    user = null;
    servers = [];
    serverId = null;
    multiUser = false;
    lastUser = null;
    serverName = null;
    serverAddress = null;
    connectingTo = null;
    libraries = [];
    playlists = 0;
    error = null;
    changed();
    await _account!.signOut();
    if (attempt != _attempt) return;
    return signIn();
  }

  /// Return from the profile picker to the existing library session.
  bool keepUser() {
    if (_provider == null || phase != Phase.users) return false;
    phase = Phase.ready;
    changed();
    return true;
  }

  /// Retry the step that failed.
  Future<void> retry() => (_again ?? start)();

  /// Switch servers and save the choice for this profile after connection succeeds.
  Future<void> chooseServer(String id) async {
    final who = _who;
    if (who == null || (id == serverId && phase == Phase.ready)) return;
    tab(const HomeRoute());
    await _useProfile(who, id);
  }

  /// An explicit [want] disables fallback to other servers.
  Future<void> _useProfile(Profile profile, [String? want]) async {
    final attempt = ++_attempt;
    final a = _account!;
    final sameUser = _who?.id == profile.id;
    if (!sameUser || (want != null && want != serverId)) lastSeason.clear();
    _who = profile;
    _again = () => _useProfile(profile, want);
    resetHomeReady();
    phase = Phase.connecting;
    error = null;
    connectingTo = null;
    user = profile;
    changed();
    try {
      if (want == null || servers.isEmpty || !sameUser) {
        final list = await a.servers();
        if (attempt != _attempt) return;
        servers = list;
      }
      if (servers.isEmpty) throw SessionMessage(t('start.noServer', {'user': profile.name}));
      final server = want != null ? await _connectTo(a, want, attempt) : await _connectFirst(a, a.savedServer(), attempt);
      if (attempt != _attempt) return;
      if (want != null) {
        await a.saveServer(server.server.id);
        if (attempt != _attempt) return;
      }
      // Configure the proxy with this server and its token for Kodi playback.
      final source = server.mediaSource();
      _mediaSource?.sendToProxy = null;
      _mediaSource = source;
      source.sendToProxy = _sendMediaSource;
      // Home reads its rows as it opens; asking now has them on their way
      // while the proxy starts and the libraries load.
      server.home().ignore();
      final (_, loadedLibraries, loadedPlaylists) = await (
        _sendMediaSource(source),
        server.libraries(),
        server.playlists(const PageRange(0, 0)).then((p) => p.total, onError: (Object e) {
          debug('session: playlists: $e');
          return 0;
        }),
      ).wait;
      if (attempt != _attempt) return;
      _provider = server;
      log('session: ${profile.name} on ${server.server.name} via ${server.server.address} (${server.server.local ? "local" : "remote"})');
      phase = Phase.ready;
      serverName = server.server.name;
      serverAddress = server.server.address;
      serverId = server.server.id;
      libraries = loadedLibraries;
      playlists = loadedPlaylists;
      changed();
    } catch (e) {
      if (attempt != _attempt) return;
      _fail(_unwrapError(e));
    }
  }

  /// Server choices shared by Settings and the error screen.
  List<({String label, String value})> serverOptions() =>
      [for (final s in servers) (label: s.owner != null ? '${s.name} · ${s.owner}' : s.name, value: s.id)];

  Future<Provider> _connectTo(Account a, String id, int attempt) async {
    final choice = servers.where((s) => s.id == id).firstOrNull;
    if (choice == null) throw SessionMessage(t('start.serverGone'));
    if (attempt == _attempt) {
      serverId = id;
      connectingTo = choice.name;
      changed();
    }
    try {
      return await a.connect(id);
    } on Unreachable {
      throw SessionMessage(t('start.notAnswering', {'server': choice.name}));
    }
  }

  /// Try the saved server, then the account's own servers, then the account
  /// service's order. If the first fails, probe the rest in parallel and take
  /// the highest-priority success.
  Future<Provider> _connectFirst(Account a, String? chosen, int attempt) async {
    int rank(ServerChoice s) => s.id == chosen ? 0 : (s.owner == null ? 1 : 2);
    final indexed = servers.indexed.toList()..sort((x, y) => rank(x.$2) - rank(y.$2) != 0 ? rank(x.$2) - rank(y.$2) : x.$1 - y.$1);
    final order = indexed.map((x) => x.$2).toList();
    final first = order.first, rest = order.sublist(1);
    try {
      return await _connectTo(a, first.id, attempt);
    } catch (e) {
      if (attempt != _attempt || rest.isEmpty) rethrow;
      log('session: $e; trying the others');
    }
    connectingTo = null;
    changed();
    final attempts = [
      for (final s in rest)
        a.connect(s.id).then<Provider?>((p) => p, onError: (Object e) {
          debug('session: ${s.name}: $e');
          return null;
        }),
    ];
    for (final probe in attempts) {
      final found = await probe;
      if (attempt != _attempt) throw StateError('superseded');
      if (found != null) {
        serverId = found.server.id;
        notice(t('start.fellBack', {'server': first.name, 'other': found.server.name}));
        return found;
      }
    }
    throw SessionMessage(t('start.noneAnswering', {'servers': order.map((s) => s.name).join(', ')}));
  }

  @override
  void dispose() {
    _signin?.cancel();
    _mediaSource?.sendToProxy = null;
    _mediaSource = null;
    _provider = null;
    _account?.dispose();
    _account = null;
    super.dispose();
  }
}

final session = Session();
