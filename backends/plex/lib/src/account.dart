// A plex.tv account as an Account: sign-in through plex.tv/link, Plex Home
// profiles and server discovery. It saves the account token, the last
// profile and its token, the add-on run it was picked in, and each
// profile's last server.

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'auth.dart';
import 'client.dart';
import 'discovery.dart';
import 'provider.dart';

const _fields = ['accountToken', 'userUuid', 'userToken', 'userRun', 'servers'];

const plexServer = ServerKind('Plex', online: true);

/// The Plex account; [text] gives the interface's sentences, such as the
/// sign-in screen's title.
Future<Account> plexAccount({required String clientId, required String productName, required String appVersion, required String Function(String key, [Map<String, Object> vars]) text, Future<String> Function() currentRun = runId}) async {
  final client = ClientConfig(clientId: clientId, product: productName, version: appVersion);
  final all = await store.load();
  return _PlexAccount(client, {for (final k in _fields) if (all[k] != null) k: all[k]}, text, currentRun);
}

class _PlexAccount implements Account {
  _PlexAccount(this._client, this._saved, this._t, this._run);

  final ClientConfig _client;
  Map<String, Object?> _saved;
  final String Function(String key, [Map<String, Object> vars]) _t;
  final Future<String> Function() _run;
  User? _account;
  List<HomeUser> _home = [];
  List<Resource> _resources = [];

  // Replies restore() asked for ahead, each used once.
  Future<List<HomeUser>>? _homeAhead;
  ({String token, Future<User?> user, Future<List<Resource>> servers})? _profileAhead;

  /// The signed-in profile, whose token reaches its servers and plex.tv.
  User? _who;
  PlexProvider? _provider;

  @override
  AddressStep? get address => null;

  @override
  PasswordStep? get password => null;

  @override
  ServerProfilesStep? get serverProfiles => null;

  @override
  bool get addsProfiles => false;

  String? _s(String key) => _saved[key] as String?;
  Map<String, String> get _servers => ((_saved['servers'] as Map?) ?? const {}).cast<String, String>();

  Future<void> _keep(Map<String, Object?> changes) async {
    _saved = {..._saved, ...changes}..removeWhere((_, v) => v == null);
    await store.save(changes);
  }

  /// Use [user]; caches hold another profile's replies.
  Profile _use(User user) {
    if (_who?.uuid != user.uuid) {
      _provider?.invalidate();
      _provider?.watchlist.forget();
    }
    _who = user;
    return Profile(id: user.uuid, name: user.title, photo: user.thumb);
  }

  void _forgetAhead() {
    _homeAhead = null;
    _profileAhead = null;
  }

  @override
  Future<bool> restore() async {
    final token = _s('accountToken'), profile = _s('userToken');
    // plex.tv takes a while over each request, so ask for what resuming the
    // last profile needs together with the account.
    if (token != null && profile != null) {
      _homeAhead = homeUsers(_client, token)..ignore();
      _profileAhead = (
        token: profile,
        user: whoAmI(_client, profile)..ignore(),
        servers: discoveryServers(_client, profile)..ignore(),
      );
    }
    _account = token != null ? await whoAmI(_client, token) : null;
    return _account != null;
  }

  @override
  Future<void> signIn(void Function(SignInCode code) show, Cancel cancel) async {
    _account = null;
    _forgetAhead();
    await _keep({'accountToken': null, 'userUuid': null, 'userToken': null, 'userRun': null});
    while (!cancel.cancelled) {
      Pin pin;
      try {
        pin = await createPin(_client, cancel: cancel);
      } on HttpCancelledException {
        return;
      }
      if (cancel.cancelled) return;
      show(SignInCode(code: pin.code, title: _t('start.signInTo', {'server': plexServer.name}), hint: _t('start.signInHint', {'site': 'plex.tv/link'})));
      while (!cancel.cancelled && pin.remaining > const Duration(seconds: 5)) {
        await cancel.wait(const Duration(seconds: 2));
        if (cancel.cancelled) return;
        String? token;
        try {
          token = await checkPin(_client, pin, cancel: cancel);
        } on HttpCancelledException {
          return;
        } catch (_) {}
        if (cancel.cancelled) return;
        if (token == null) continue;
        User? account;
        try {
          account = await whoAmI(_client, token, cancel: cancel);
        } on HttpCancelledException {
          return;
        }
        if (cancel.cancelled) return;
        if (account == null) throw const SessionMessage('plex.tv rejected the new sign-in');
        await _keep({'accountToken': token});
        if (cancel.cancelled) return;
        _account = account;
        return;
      }
    }
  }

  @override
  Future<void> signOut() async {
    _provider?.invalidate();
    _provider?.watchlist.forget();
    _provider = null;
    _account = null;
    _who = null;
    _resources = [];
    _forgetAhead();
    _saved = {};
    await store.save({for (final k in _fields) k: null});
  }

  @override
  Future<List<Profile>> profiles() async {
    if (_account?.home != true) return [];
    final ahead = _homeAhead;
    _homeAhead = null;
    _home = await (ahead ?? homeUsers(_client, _s('accountToken')!));
    if (_home.length < 2) return [];
    return [for (final u in _home) Profile(id: u.uuid, name: u.title, photo: u.thumb, protected: u.protected)];
  }

  @override
  String? lastProfile() => _s('userUuid');

  @override
  Future<Profile> useAccount() async => _use(_account!);

  @override
  Future<Profile?> resume(bool auto) async {
    // A restart within the same add-on run keeps the profile in use.
    final run = await _run();
    final sameRun = _s('userRun') == run;
    final uuid = _s('userUuid'), token = _s('userToken');
    final ahead = _profileAhead;
    if (!(auto || sameRun) || uuid == null || token == null) return null;
    final user = await (ahead?.token == token ? ahead!.user : whoAmI(_client, token));
    if (user == null || user.uuid != uuid) return null;
    if (!sameRun) await _keep({'userRun': run});
    return _use(user);
  }

  @override
  Future<Profile> pick(Profile profile, [String? pin]) async {
    final user = _home.where((u) => u.uuid == profile.id).firstOrNull;
    if (user == null) throw StateError('no profile ${profile.name}');
    _forgetAhead();
    final switched = await switchUser(_client, _s('accountToken')!, user, pin);
    await _keep({'userUuid': switched.uuid, 'userToken': switched.authToken, 'userRun': await _run()});
    return _use(switched);
  }

  @override
  Future<List<ServerChoice>> servers() async {
    final who = _who;
    if (who == null) throw StateError('no profile');
    final ahead = _profileAhead;
    _forgetAhead();
    _resources = await (ahead?.token == who.authToken ? ahead!.servers : discoveryServers(_client, who.authToken));
    return [for (final r in _resources) ServerChoice(id: r.clientIdentifier, name: r.name, owner: r.owned ? null : r.sourceTitle)];
  }

  @override
  String? savedServer() => _who == null ? null : _servers[_who!.uuid];

  @override
  Future<void> saveServer(String id) async {
    final who = _who;
    if (who != null && _servers[who.uuid] != id) await _keep({'servers': {..._servers, who.uuid: id}});
  }

  @override
  Future<Provider> connect(String id) async {
    final resource = _resources.where((r) => r.clientIdentifier == id).firstOrNull;
    final who = _who;
    if (resource == null || who == null) throw SessionMessage(_t('start.serverGone'));
    final server = await connectTo(_client, resource, who.authToken);
    return _provider = PlexProvider(server, () => who.authToken);
  }

  @override
  void dispose() => _client.dispose();
}

const discoveryServers = servers;
const connectTo = connect;
