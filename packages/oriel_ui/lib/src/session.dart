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

  /// Server selected ahead of profile picking when profiles live per server.
  ({String id, bool save, List<Profile> users, String? lastUser, bool multiUser})? _pendingServer;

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
      _ => t('start.failed'),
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
    if (a.serverProfiles != null) return _selectServer(a, attempt);
    return _pickProfile(a, attempt);
  }

  Future<void> _pickProfile(Account a, int attempt, {String? selectedServer, bool saveServer = false}) async {
    final found = await a.profiles();
    if (attempt != _attempt) return;
    if (found.isEmpty) {
      multiUser = false;
      final accountUser = await a.useAccount();
      if (attempt != _attempt) return;
      return _useProfile(accountUser, want: selectedServer, save: saveServer);
    }

    // Automatic sign-in reuses the last profile without asking for a PIN.
    final resumed = await a.resume(found.length == 1 || prefs.autoSignIn);
    if (attempt != _attempt) return;
    if (selectedServer != null && resumed == null) {
      _pendingServer = (id: selectedServer, save: saveServer, users: users, lastUser: lastUser, multiUser: multiUser);
    }
    multiUser = found.length > 1;
    lastUser = a.lastProfile();
    if (resumed != null) return _useProfile(resumed, want: selectedServer, save: saveServer);
    phase = Phase.users;
    users = found;
    changed();
  }

  Future<void> _selectServer(Account a, int attempt, [String? want]) async {
    final step = a.serverProfiles!;
    _again = () => _selectServer(a, ++_attempt, want);
    resetHomeReady();
    phase = Phase.connecting;
    error = null;
    connectingTo = null;
    changed();
    try {
      if (want == null || servers.isEmpty) {
        final list = await a.servers();
        if (attempt != _attempt) return;
        servers = list;
      }
      if (servers.isEmpty) throw SessionMessage(t('start.noServerAccount'));
      final order = _serversToTry(want, a.savedServer());
      final selected = await _openFirst(order, (id) async {
        await step.reach(id);
        return id;
      }, attempt);
      if (attempt != _attempt) return;
      step.select(selected);
      await _pickProfile(a, attempt, selectedServer: selected, saveServer: want != null || (a.savedServer() == null && selected == order.first.id));
    } catch (e) {
      if (attempt == _attempt) _fail(_unwrapError(e));
    }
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
    final pending = _pendingServer;
    _pendingServer = null;
    final target = _account?.serverProfiles != null ? (pending?.id ?? serverId) : null;
    await _useProfile(picked, want: target, save: pending?.save ?? false);
  }

  Future<void> changeUser() async {
    final attempt = ++_attempt;
    _signin?.cancel();
    try {
      final found = await _account!.profiles();
      if (attempt != _attempt) return;
      _pendingServer = null;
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
    _pendingServer = null;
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
    if (_pendingServer case final previous?) {
      _account?.serverProfiles?.revert();
      users = previous.users;
      lastUser = previous.lastUser;
      multiUser = previous.multiUser;
      _pendingServer = null;
    }
    phase = Phase.ready;
    changed();
    return true;
  }

  /// Retry the step that failed.
  Future<void> retry() => (_again ?? start)();

  /// Switch servers and save the choice for this profile after connection succeeds.
  Future<void> chooseServer(String id) async {
    final a = _account;
    if (a == null || (id == serverId && phase == Phase.ready)) return;
    if (a.serverProfiles != null) {
      tab(const HomeRoute());
      await _selectServer(a, ++_attempt, id);
      return;
    }
    final who = _who;
    if (who == null) return;
    tab(const HomeRoute());
    await _useProfile(who, want: id, save: true);
  }

  /// An explicit [want] disables fallback to other servers. Set [save] only
  /// when the user chose the server directly, not on automatic fallback.
  Future<void> _useProfile(Profile profile, {String? want, bool save = false}) async {
    final attempt = ++_attempt;
    final a = _account!;
    final sameUser = _who?.id == profile.id;
    if (!sameUser || (want != null && want != serverId)) lastSeason.clear();
    _who = profile;
    _again = () => _useProfile(profile, want: want, save: save);
    resetHomeReady();
    phase = Phase.connecting;
    error = null;
    connectingTo = null;
    user = profile;
    changed();
    try {
      if (want == null || servers.isEmpty || (!sameUser && a.serverProfiles == null)) {
        final list = await a.servers();
        if (attempt != _attempt) return;
        servers = list;
      }
      if (servers.isEmpty) throw SessionMessage(t('start.noServer', {'user': profile.name}));
      final order = _serversToTry(want, a.savedServer());
      serverId = order.first.id;
      final server = await _openFirst(order, a.connect, attempt);
      if (attempt != _attempt) return;
      serverId = server.server.id;
      if (save) {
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

  /// The servers to try: [want] alone, or every one with [saved] first, then
  /// the account's own, then the account service's order.
  List<ServerChoice> _serversToTry(String? want, String? saved) {
    if (want != null) return [servers.where((s) => s.id == want).firstOrNull ?? (throw SessionMessage(t('start.serverGone')))];
    int rank(ServerChoice s) => s.id == saved ? 0 : (s.owner == null ? 1 : 2);
    final ranked = servers.indexed.toList()..sort((x, y) => rank(x.$2) != rank(y.$2) ? rank(x.$2) - rank(y.$2) : x.$1 - y.$1);
    return [for (final (_, s) in ranked) s];
  }

  /// [open] the first of [order]. If that fails, open the rest at once and take
  /// the earliest in the order that succeeds. The others can finish later, so
  /// nothing [open] changes may depend on which was last.
  Future<T> _openFirst<T extends Object>(List<ServerChoice> order, Future<T> Function(String id) open, int attempt) async {
    final first = order.first, rest = order.sublist(1);
    connectingTo = first.name;
    changed();
    try {
      return await open(first.id);
    } catch (e) {
      final failure = e is Unreachable ? SessionMessage(t('start.notAnswering', {'server': first.name})) : e;
      if (attempt != _attempt || rest.isEmpty) throw failure;
      log('session: $failure; trying the others');
    }
    connectingTo = null;
    changed();
    final attempts = [
      for (final s in rest)
        open(s.id).then<T?>((v) => v, onError: (Object e) {
          debug('session: ${s.name}: $e');
          return null;
        }),
    ];
    for (final (i, pending) in attempts.indexed) {
      final opened = await pending;
      if (attempt != _attempt) throw StateError('superseded');
      if (opened != null) {
        notice(t('start.fellBack', {'server': first.name, 'other': rest[i].name}));
        return opened;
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
