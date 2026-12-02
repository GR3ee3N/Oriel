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
import 'package:oriel_media/oriel_media.dart' hide Stream;

import 'data.dart';
import 'fonts.dart';
import 'i18n.dart';
import 'prefs.dart';
import 'router.dart';
import 'servers.dart';

enum Phase { loading, address, signin, users, connecting, ready, error }

/// Opens the app's account; each app passes its backend's.
typedef AccountFactory = Future<Account> Function(String clientId);

class Session with ChangeNotifier {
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

  void changed() => notifyListeners();
}

final session = Session();

late AccountFactory openAccount;
Account? _account;
Provider? _connected;
MediaSource? _mediaSource;

Future<void> _sendMediaSource(MediaSource source) async {
  await bridge.call('media-source', {'base': source.base, 'headers': source.headers});
}

/// Profile retained for server switching, including during connection.
Profile? _who;

/// Retry action for the failed sign-in or connection step.
Future<void> Function() _again = start;
Cancel? _signin;

/// Show the failure as a sentence; the raw error goes to the log. Errors
/// thrown with t() text are already sentences.
void _fail(Object e) {
  log('session: $e');
  session
    ..phase = Phase.error
    ..error = switch (e) {
      ServerError(:final status) => t('start.httpError', {'status': status}),
      Offline() => t('start.offline'),
      _ => e.toString().replaceFirst('Exception: ', ''),
    }
    ..changed();
}

String uuid() {
  final r = Random.secure();
  final b = List.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

Future<void> start() async {
  _again = start;
  session
    ..phase = Phase.loading
    ..error = null
    ..changed();
  try {
    final saved = await store.load();
    loadPrefs(saved);
    bridge.send('debug-log', {'on': prefs.debugLog});
    loadFontsAsked(saved);
    var clientId = saved['clientId'] as String?;
    if (clientId == null) {
      clientId = uuid();
      await store.save({'clientId': clientId});
    }
    final a = _account = await openAccount(clientId);
    session
      ..canAddUser = a.addsProfiles
      ..canUsePassword = a.password != null;
    if (a.address != null && !a.address!.known()) {
      session
        ..phase = Phase.address
        ..changed();
      return;
    }
    if (!await a.restore()) return await signIn();
    await _afterSignIn(a);
  } catch (e) {
    _fail(e);
  }
}

Future<void> _afterSignIn(Account a) async {
  session.multiUser = false;
  final users = await a.profiles();
  if (users.isEmpty) return _useProfile(await a.useAccount());
  session
    ..multiUser = users.length > 1
    ..lastUser = a.lastProfile();
  // Automatic sign-in reuses the last profile without asking for a PIN.
  final resumed = await a.resume(users.length == 1 || prefs.autoSignIn);
  if (resumed != null) return _useProfile(resumed);
  session
    ..phase = Phase.users
    ..users = users
    ..changed();
}

/// Wait for the user to enter a sign-in code, renewing expired codes.
Future<void> signIn() async {
  _signin?.cancel();
  final cancel = _signin = Cancel();
  final a = _account!;
  try {
    await a.signIn((code) {
      session
        ..phase = Phase.signin
        ..code = code
        ..changed();
    }, cancel);
    if (!cancel.cancelled) await _afterSignIn(a);
  } catch (e) {
    if (!cancel.cancelled) _fail(e);
  }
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
  try {
    await _afterSignIn(a);
  } catch (e) {
    _fail(e);
  }
}

/// Sign in another person beside the saved profiles.
Future<void> addUser() => signIn();

/// A wrong PIN throws ServerError for the picker to display.
Future<void> pickUser(Profile user, [String? pin]) async {
  final picked = await _account!.pick(user, pin);
  session
    ..lastUser = picked.id
    ..picks += 1;
  // Return to Home because library access differs between profiles.
  tab(const HomeRoute());
  await _useProfile(picked);
}

Future<void> changeUser() async {
  try {
    session
      ..users = await _account!.profiles()
      ..phase = Phase.users
      ..changed();
  } catch (e) {
    _fail(e);
  }
}

/// Forget the sign-in and its profile, then show a new sign-in code.
Future<void> signOut() async {
  _mediaSource?.sendToProxy = null;
  _mediaSource = null;
  _connected = null;
  setProvider(null);
  _who = null;
  lastSeason.clear();
  session
    ..servers = []
    ..serverId = null;
  await _account!.signOut();
  return signIn();
}

/// Return from the profile picker to the existing library session.
bool keepUser() {
  if (_connected == null || session.phase != Phase.users) return false;
  session
    ..phase = Phase.ready
    ..changed();
  return true;
}

/// Retry the step that failed.
Future<void> retry() => _again();

/// Switch servers and save the choice for this profile after connection succeeds.
Future<void> chooseServer(String id) async {
  final who = _who;
  if (who == null || (id == session.serverId && session.phase == Phase.ready)) return;
  tab(const HomeRoute());
  await _useProfile(who, id);
}

/// An explicit [want] disables fallback to other servers.
Future<void> _useProfile(Profile user, [String? want]) async {
  final a = _account!;
  final sameUser = _who?.id == user.id;
  if (!sameUser || (want != null && want != session.serverId)) lastSeason.clear();
  _who = user;
  _again = () => _useProfile(user, want);
  resetHomeReady();
  session
    ..phase = Phase.connecting
    ..error = null
    ..connectingTo = null
    ..user = user
    ..changed();
  try {
    if (want == null || session.servers.isEmpty || !sameUser) session.servers = await a.servers();
    if (session.servers.isEmpty) throw Exception(t('start.noServer', {'user': user.name}));
    final server = want != null ? await _connectTo(a, want) : await _connectFirst(a, a.savedServer());
    if (want != null) await a.saveServer(server.server.id);
    // Configure the proxy with this server and its token for Kodi playback.
    final source = server.mediaSource();
    _mediaSource?.sendToProxy = null;
    _mediaSource = source;
    source.sendToProxy = _sendMediaSource;
    await _sendMediaSource(source);
    final (libraries, playlists) = await (
      server.libraries(),
      server.playlists(const Page(0, 0)).then((p) => p.total, onError: (_) => 0),
    ).wait;
    _connected = server;
    setProvider(server);
    log('session: ${user.name} on ${server.server.name} via ${server.server.address}');
    session
      ..phase = Phase.ready
      ..serverName = server.server.name
      ..serverAddress = server.server.address
      ..serverId = server.server.id
      ..libraries = libraries
      ..playlists = playlists
      ..changed();
  } catch (e) {
    _fail(e is ParallelWaitError ? (e.errors as (Object?, Object?)).$1 ?? e : e);
  }
}

/// Server choices shared by the account menu, Settings and error screen.
List<({String label, String value})> serverOptions() =>
    [for (final s in session.servers) (label: s.owner != null ? '${s.name} · ${s.owner}' : s.name, value: s.id)];

Future<Provider> _connectTo(Account a, String id) async {
  final choice = session.servers.where((s) => s.id == id).firstOrNull;
  if (choice == null) throw Exception(t('start.serverGone'));
  session
    ..serverId = id
    ..connectingTo = choice.name
    ..changed();
  try {
    return await a.connect(id);
  } on Unreachable {
    throw Exception(t('start.notAnswering', {'server': choice.name}));
  }
}

/// Try the saved server, then the account's own servers, then the account
/// service's order. If the first fails, probe the rest in parallel and take
/// the highest-priority success.
Future<Provider> _connectFirst(Account a, String? chosen) async {
  int rank(ServerChoice s) => s.id == chosen ? 0 : (s.owner == null ? 1 : 2);
  final indexed = session.servers.indexed.toList()..sort((x, y) => rank(x.$2) - rank(y.$2) != 0 ? rank(x.$2) - rank(y.$2) : x.$1 - y.$1);
  final order = indexed.map((x) => x.$2).toList();
  final first = order.first, rest = order.sublist(1);
  try {
    return await _connectTo(a, first.id);
  } catch (e) {
    if (rest.isEmpty) rethrow;
    log('session: $e; trying the others');
  }
  session
    ..connectingTo = null
    ..changed();
  final attempts = [for (final s in rest) a.connect(s.id).then<Provider?>((p) => p, onError: (_) => null)];
  for (final attempt in attempts) {
    final found = await attempt;
    if (found != null) {
      session.serverId = found.server.id;
      notice(t('start.fellBack', {'server': first.name, 'other': found.server.name}));
      return found;
    }
  }
  throw Exception(t('start.noneAnswering', {'servers': order.map((s) => s.name).join(', ')}));
}
