// Emby account: supports both Emby Connect (cloud PIN sign-in at emby.media/pin
// with automatic local/remote server discovery and multi-server switching) and
// direct local server sign-in (LAN discovery or typed address + username and
// password, keeping multiple local profiles on the box).

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'client.dart';
import 'connect.dart';
import 'discovery.dart' as discovery;
import 'provider.dart';

typedef _User = ({String id, String name, String token, String? photoTag});
typedef _Saved = ({String address, String id, String name});
typedef _Connect = ({String id, String token, String name, String? photo});

const _pollEvery = Duration(seconds: 3);

Map<String, Object?> _userJson(_User u) => {'id': u.id, 'name': u.name, 'token': u.token, 'photoTag': ?u.photoTag};
_User _userOf(Map j) => (id: j['id'] as String, name: j['name'] as String, token: j['token'] as String, photoTag: j['photoTag'] as String?);
Map<String, Object?> _connectJson(_Connect c) => {'id': c.id, 'token': c.token, 'name': c.name, 'photo': ?c.photo};
_Connect _connectOf(Map j) => (id: j['id'] as String, token: j['token'] as String, name: j['name'] as String, photo: j['photo'] as String?);
String? _photoOf(String address, String id, Object? tag) => tag is String && tag.isNotEmpty ? '$address/Users/$id/Images/Primary?Tag=$tag&MaxHeight=240' : null;

const _port = 8096;

const embyServer = ServerKind('Emby', port: _port);

/// The Emby account; [text] gives the interface's sentences.
Future<Account> embyAccount({
  required String clientId,
  required String productName,
  required String appVersion,
  required Text text,
  String connectUrl = defaultConnectUrl,
  Duration pollEvery = _pollEvery,
  Store? settings,
  Future<String> Function() currentRun = runId,
}) async {
  final client = ClientConfig(deviceId: clientId, product: productName, version: appVersion);
  final connect = ConnectClient(client, baseUrl: connectUrl);
  final storage = settings ?? store;
  final saved = await storage.load();
  final s = saved['server'] as Map?;
  final c = saved['connect'] as Map?;
  return _EmbyAccount(
    client,
    connect,
    text,
    pollEvery,
    c == null ? null : _connectOf(c),
    saved['connectServerId'] as String?,
    s == null ? null : (address: s['address'] as String, id: s['id'] as String, name: s['name'] as String),
    [for (final u in (saved['users'] as List? ?? const [])) _userOf(u as Map)],
    saved['userId'] as String?,
    saved['userRun'] as String?,
    storage,
    currentRun,
  );
}

class _EmbyAccount implements Account {
  _EmbyAccount(
    this._client,
    this._connectClient,
    this._t,
    this._pollInterval,
    this._connect,
    this._connectServerId,
    this._server,
    this._users,
    this._savedUser,
    this._savedRun,
    this._store,
    this._run,
  );

  final ClientConfig _client;
  final ConnectClient _connectClient;
  final Text _t;
  final Duration _pollInterval;
  final TrackChoices _choices = TrackChoices();
  _Connect? _connect;
  String? _connectServerId;
  List<ConnectServer> _connectServers = const [];
  _Saved? _server;
  List<_User> _users;
  String? _savedUser, _savedRun;
  final Store _store;
  final Future<String> Function() _run;
  _User? _current;
  EmbyProvider? _provider;

  Profile _profileOf(_User u) => Profile(id: u.id, name: u.name, photo: _server == null ? null : _photoOf(_server!.address, u.id, u.photoTag));

  Future<void> _keepUsers() => _store.save({'users': [for (final u in _users) _userJson(u)]});

  Future<Profile> _use(_User user) async {
    if (_current?.id != user.id) {
      _provider?.invalidate();
      _choices.clear();
    }
    final run = await _run();
    _current = user;
    _savedUser = user.id;
    _savedRun = run;
    await _store.save({'userId': user.id, 'userRun': run});
    return _profileOf(user);
  }

  /// Whether the server still accepts the user's token; forgets it when not.
  Future<bool> _valid(_User user) async {
    try {
      await _client.request(_server!.address, '/Users/${user.id}', token: user.token);
      return true;
    } on ServerError catch (e) {
      if (e.status != 401) rethrow;
      _users = _users.where((u) => u.id != user.id).toList();
      await _keepUsers();
      return false;
    }
  }

  /// Keep the first address that answers as an Emby server, as server [id]
  /// when given; whether one did.
  Future<bool> _reach(List<String> addresses, [String? id]) async {
    debug('discovery: probing ${addresses.join(', ')}');
    for (final address in addresses) {
      Map? info;
      try {
        info = await _client.request(address, '/System/Info/Public', timeout: const Duration(seconds: 5)) as Map?;
      } catch (e) {
        debug('discovery: probe $address failed: $e');
        continue;
      }
      final found = info?['Id'];
      if (found is! String || found.isEmpty || (id != null && found != id)) {
        debug('discovery: probe $address did not match server');
        continue;
      }
      // Jellyfin answers the same request on the same port, naming itself.
      if ('${info!['ProductName']}'.contains('Jellyfin')) {
        debug('discovery: probe $address answered as Jellyfin');
        continue;
      }
      if (_server?.id != found) {
        _users = [];
        _forgetUser();
      }
      _forgetConnect();
      _server = (address: address, id: found, name: info['ServerName'] as String? ?? Uri.parse(address).host);
      debug('discovery: chose $address (${_server!.name})');
      await _store.save({
        'connect': null,
        'connectServerId': null,
        'server': {'address': address, 'id': found, 'name': _server!.name},
        'users': [for (final u in _users) _userJson(u)],
        'userId': _savedUser,
        'userRun': _savedRun,
      });
      return true;
    }
    return false;
  }

  void _forgetUser() {
    _current = null;
    _savedUser = null;
    _savedRun = null;
    _provider?.invalidate();
    _provider = null;
    _choices.clear();
  }

  void _forgetConnect() {
    _connect = null;
    _connectServerId = null;
    _connectServers = const [];
  }

  Future<void> _clearDirectServer() async {
    _server = null;
    _users = [];
    _forgetUser();
    await _store.save({'server': null, 'users': const [], 'userId': null, 'userRun': null});
  }

  /// Keep a signed-in local user as a profile beside the others and use it.
  Future<void> _added(Map auth) async {
    final u = auth['User'] as Map;
    final id = u['Id'] as String;
    final tag = u['PrimaryImageTag'];
    final user = (id: id, name: u['Name'] as String? ?? '', token: auth['AccessToken'] as String, photoTag: tag is String && tag.isNotEmpty ? tag : null);
    _users = [..._users.where((x) => x.id != id), user];
    await _keepUsers();
    await _use(user);
  }

  late final _Password _passwordStep = _Password(this);

  @override
  late final AddressStep address = _Address(this);

  @override
  PasswordStep? get password => _server != null ? _passwordStep : null;

  @override
  ServerProfilesStep? get serverProfiles => null;

  @override
  bool get addsProfiles => _server != null;

  @override
  Future<bool> restore() async {
    final connect = _connect;
    if (connect != null) {
      try {
        final u = await _connectClient.user(connect.id, connect.token);
        if (u.name != connect.name || u.photo != connect.photo) {
          _connect = (id: connect.id, token: connect.token, name: u.name, photo: u.photo);
          await _store.save({'connect': _connectJson(_connect!)});
        }
        return true;
      } on ServerError catch (e) {
        if (e.status != 401 && e.status != 403) rethrow;
        _forgetConnect();
        await _store.save({'connect': null, 'connectServerId': null});
        return false;
      }
    }
    if (_server == null) return false;
    final last = _users.where((u) => u.id == _savedUser).firstOrNull ?? _users.firstOrNull;
    if (last != null) await _valid(last);
    return _users.isNotEmpty;
  }

  @override
  Future<void> signIn(void Function(SignInCode code) show, Cancel cancel) async {
    // Direct local server mode: local Emby servers take no codes, only password.
    if (_server != null) {
      show(SignInCode(code: '', title: _t('start.signInTo', {'server': _server!.name}), hint: ''));
      return cancel.whenCancelled;
    }
    // Online Emby Connect mode: request a short PIN, poll until confirmed or
    // expired, and renew automatically if it expires.
    while (!cancel.cancelled) {
      final created = await _connectClient.createPin(cancel: cancel);
      if (cancel.cancelled) return;
      show(SignInCode(
        code: created.pin,
        title: _t('start.signInTo', {'server': 'Emby Connect'}),
        hint: _t('start.signInHint', {'site': 'emby.media/pin'}),
      ));
      while (!cancel.cancelled) {
        await cancel.wait(_pollInterval);
        if (cancel.cancelled) return;
        ({bool confirmed, bool expired}) status;
        try {
          status = await _connectClient.pinStatus(created.pin, created.deviceId, cancel: cancel);
        } on HttpCancelledException {
          return;
        } on Offline catch (e) {
          debug('emby connect: pin poll offline: $e');
          continue;
        } on ServerError catch (e) {
          if (e.status >= 500) {
            debug('emby connect: pin poll error: $e');
            continue;
          }
          rethrow;
        }
        if (status.expired) break;
        if (!status.confirmed) continue;
        final auth = await _connectClient.authenticatePin(created.pin, created.deviceId, cancel: cancel);
        if (cancel.cancelled) return;
        ConnectUser? info;
        try {
          info = await _connectClient.user(auth.userId, auth.token);
        } catch (e) {
          debug('emby connect: profile lookup failed: $e');
        }
        final next = (id: auth.userId, token: auth.token, name: info?.name ?? 'Emby Connect', photo: info?.photo);
        _forgetConnect();
        _connect = next;
        _server = null;
        _users = [];
        _forgetUser();
        await _store.save({
          'connect': _connectJson(next),
          'connectServerId': null,
          'server': null,
          'users': const [],
          'userId': null,
          'userRun': null,
        });
        return;
      }
    }
  }

  @override
  Future<void> signOut() async {
    if (_connect != null) {
      _forgetConnect();
      _forgetUser();
      await _store.save({'connect': null, 'connectServerId': null});
      return;
    }
    final gone = _current;
    if (gone == null) return;
    try {
      await _client.request(_server!.address, '/Sessions/Logout', method: 'POST', token: gone.token);
    } catch (_) {}
    _users = _users.where((u) => u.id != gone.id).toList();
    _forgetUser();
    await _store.save({'users': [for (final u in _users) _userJson(u)], 'userId': null, 'userRun': null});
  }

  @override
  Future<List<Profile>> profiles() async => _connect != null ? const [] : (_users.length > 1 ? _users.map(_profileOf).toList() : const []);

  @override
  String? lastProfile() => _connect != null ? _connect!.id : (_current?.id ?? _savedUser);

  @override
  Future<Profile> useAccount() async {
    final connect = _connect;
    if (connect != null) {
      return Profile(id: connect.id, name: connect.name, photo: connect.photo);
    }
    final only = _users.firstOrNull;
    if (only == null) throw SessionMessage(_t('start.noUser'));
    return _use(only);
  }

  @override
  Future<Profile?> resume(bool auto) async {
    if (_connect != null) return useAccount();
    final last = _users.where((u) => u.id == (_current?.id ?? _savedUser)).firstOrNull;
    final run = await _run();
    if (last == null || !(auto || _savedRun == run || _current?.id == last.id)) return null;
    return _use(last);
  }

  @override
  Future<Profile> pick(Profile profile, [String? pin]) async {
    if (_connect != null) return useAccount();
    final user = _users.where((u) => u.id == profile.id).firstOrNull;
    if (user == null || !await _valid(user)) throw SessionMessage(_t('start.signedOut', {'user': profile.name}));
    return _use(user);
  }

  @override
  Future<List<ServerChoice>> servers() async {
    final connect = _connect;
    if (connect != null) {
      _connectServers = await _connectClient.servers(connect.id, connect.token);
      return [for (final s in _connectServers) ServerChoice(id: s.id, name: s.name)];
    }
    return _server == null ? const [] : [ServerChoice(id: _server!.id, name: _server!.name)];
  }

  @override
  String? savedServer() => _connect != null ? _connectServerId : _server?.id;

  @override
  Future<void> saveServer(String id) async {
    if (_connect == null) return;
    _connectServerId = id;
    await _store.save({'connectServerId': id});
  }

  @override
  Future<Provider> connect(String id) async {
    final connect = _connect;
    if (connect != null) {
      var target = _connectServers.where((s) => s.id == id).firstOrNull;
      if (target == null) {
        _connectServers = await _connectClient.servers(connect.id, connect.token);
        target = _connectServers.where((s) => s.id == id).firstOrNull;
      }
      if (target == null) throw SessionMessage(_t('start.serverGone'));
      final server = await _connectClient.connectServer(target, connect.id);
      _provider?.invalidate();
      return _provider = EmbyProvider(server, _t, choices: _choices);
    }
    final server = _server, user = _current;
    if (server == null || user == null) throw SessionMessage(_t('start.serverGone'));
    return _provider = EmbyProvider(Server(server.address, server.id, server.name, user.id, user.token, client: _client), _t, choices: _choices);
  }

  @override
  void dispose() => _client.dispose();
}

class _Address implements AddressStep {
  _Address(this._a);
  final _EmbyAccount _a;

  @override
  bool known() => _a._server != null;

  @override
  bool get optional => true;

  @override
  Future<void> clear() => _a._clearDirectServer();

  @override
  Future<void> set(String text) async {
    if (!await _a._reach(addressCandidates(text, _port))) throw SessionMessage(_a._t('address.notFound', {'address': text.trim()}));
  }

  @override
  Future<void> choose(FoundServer found) async {
    if (!await _a._reach(found.addresses, found.id)) throw SessionMessage(_a._t('start.notAnswering', {'server': found.name}));
  }

  @override
  Stream<FoundServer> find() => discovery.find();
}

class _Password implements PasswordStep {
  _Password(this._a);
  final _EmbyAccount _a;

  @override
  Future<List<Profile>> users() async {
    final at = _a._server!.address;
    try {
      final list = await _a._client.request(at, '/Users/Public') as List? ?? const [];
      return [
        for (final u in list.cast<Map>())
          Profile(id: u['Id'] as String, name: u['Name'] as String? ?? '', photo: _photoOf(at, u['Id'] as String, u['PrimaryImageTag']), protected: u['HasPassword'] == true),
      ];
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> signIn(String name, String password) async =>
      _a._added(await _a._client.request(_a._server!.address, '/Users/AuthenticateByName', method: 'POST', body: {'Username': name, 'Pw': password}) as Map);
}
