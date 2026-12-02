// A Jellyfin server's users as an Account. The user picks a server found on
// the network or types its address; each person then signs in with Quick
// Connect, approving the code shown in a browser where they're signed in to
// the server, or with their user name and password. Servers can hide their
// user list, so the profiles are the users who signed in on this box, each
// with its own token; signing in again adds another.

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart' hide Stream;

import 'api.dart' as api;
import 'client.dart';
import 'discovery.dart' as discovery;
import 'playback.dart' as playback;
import 'provider.dart';

/// Quick Connect codes last ten minutes on the server; start a new one before.
const _codeLife = Duration(minutes: 9);

typedef _User = ({String id, String name, String token, String? photo});
typedef _Saved = ({String address, String id, String name});

Map<String, Object?> _userJson(_User u) => {'id': u.id, 'name': u.name, 'token': u.token, 'photo': ?u.photo};
_User _userOf(Map j) => (id: j['id'] as String, name: j['name'] as String, token: j['token'] as String, photo: j['photo'] as String?);
Profile _profileOf(_User u) => Profile(id: u.id, name: u.name, photo: u.photo);
String? _photoOf(String address, String id, Object? tag) => tag is String ? '$address/Users/$id/Images/Primary?tag=$tag&maxHeight=240' : null;

/// The Jellyfin account; [text] gives the interface's sentences.
Future<Account> jellyfinAccount({required String clientId, required String productName, required String appVersion, required Text text}) async {
  setDeviceId(clientId);
  product = productName;
  version = appVersion;
  final saved = await store.load();
  final s = saved['server'] as Map?;
  return _JellyfinAccount(
    text,
    s == null ? null : (address: s['address'] as String, id: s['id'] as String, name: s['name'] as String),
    [for (final u in (saved['users'] as List? ?? const [])) _userOf(u as Map)],
    saved['userId'] as String?,
    saved['userRun'] as String?,
  );
}

class _JellyfinAccount implements Account {
  _JellyfinAccount(this._t, this._server, this._users, this._savedUser, this._savedRun);

  final Text _t;
  _Saved? _server;
  List<_User> _users;
  final String? _savedUser, _savedRun;
  _User? _current;

  Future<void> _keepUsers() => store.save({'users': [for (final u in _users) _userJson(u)]});

  Future<Profile> _use(_User user) async {
    if (_current?.id != user.id) {
      api.invalidate();
      playback.choices.clear();
    }
    _current = user;
    await store.save({'userId': user.id, 'userRun': await runId()});
    return _profileOf(user);
  }

  /// Whether the server still accepts the user's token; forgets it when not.
  Future<bool> _valid(_User user) async {
    try {
      await request(_server!.address, '/Users/Me', token: user.token);
      return true;
    } on ServerError catch (e) {
      if (e.status != 401) rethrow;
      _users = _users.where((u) => u.id != user.id).toList();
      await _keepUsers();
      return false;
    }
  }

  /// Keep the first address that answers as a Jellyfin server, as server
  /// [id] when given; whether one did.
  Future<bool> _reach(List<String> addresses, [String? id]) async {
    for (final address in addresses) {
      Map? info;
      try {
        info = await request(address, '/System/Info/Public', timeout: const Duration(seconds: 5)) as Map?;
      } catch (_) {
        continue;
      }
      final found = info?['Id'];
      if (found is! String || found.isEmpty || (id != null && found != id)) continue;
      if (_server?.id != found) {
        _users = [];
        api.invalidate();
        playback.choices.clear();
      }
      _server = (address: address, id: found, name: info!['ServerName'] as String? ?? Uri.parse(address).host);
      await store.save({
        'server': {'address': address, 'id': found, 'name': _server!.name},
        'users': [for (final u in _users) _userJson(u)],
      });
      return true;
    }
    return false;
  }

  /// Keep a signed-in user as a profile beside the others and use it.
  Future<void> _added(Map auth) async {
    final u = auth['User'] as Map;
    final id = u['Id'] as String;
    final user = (id: id, name: u['Name'] as String? ?? '', token: auth['AccessToken'] as String, photo: _photoOf(_server!.address, id, u['PrimaryImageTag']));
    _users = [..._users.where((x) => x.id != id), user];
    await _keepUsers();
    await _use(user);
  }

  @override
  late final AddressStep address = _Address(this);

  @override
  late final PasswordStep password = _Password(this);

  @override
  bool get addsProfiles => true;

  @override
  Future<bool> restore() async {
    if (_server == null) return false;
    final last = _users.where((u) => u.id == _savedUser).firstOrNull ?? _users.firstOrNull;
    if (last != null) await _valid(last);
    return _users.isNotEmpty;
  }

  @override
  Future<void> signIn(void Function(SignInCode code) show, Cancel cancel) async {
    final at = _server!;
    final title = _t('start.signInTo', {'server': at.name});
    // Without Quick Connect the sign-in screen offers only the password.
    if (await request(at.address, '/QuickConnect/Enabled') != true) {
      show(SignInCode(code: '', title: title, hint: ''));
      return cancel.whenCancelled;
    }
    while (!cancel.cancelled) {
      final started = DateTime.now();
      var qc = await request(at.address, '/QuickConnect/Initiate', method: 'POST') as Map;
      if (cancel.cancelled) return;
      show(SignInCode(code: qc['Code'] as String, title: title, hint: _t('start.quickConnectHint', {'server': at.name})));
      while (!cancel.cancelled && DateTime.now().difference(started) < _codeLife) {
        await cancel.wait(const Duration(seconds: 2));
        if (cancel.cancelled) return;
        try {
          qc = await request(at.address, '/QuickConnect/Connect', params: {'secret': qc['Secret']}) as Map;
        } on JellyfinError catch (e) {
          // The server forgets an expired code; start a new one.
          if (e.status == 404 || e.status == 401) break;
          rethrow;
        }
        if (qc['Authenticated'] != true) continue;
        await _added(await request(at.address, '/Users/AuthenticateWithQuickConnect', method: 'POST', body: {'Secret': qc['Secret']}) as Map);
        return;
      }
    }
  }

  @override
  Future<void> signOut() async {
    final gone = _current;
    if (gone == null) return;
    try {
      await request(_server!.address, '/Sessions/Logout', method: 'POST', token: gone.token);
    } catch (_) {}
    _users = _users.where((u) => u.id != gone.id).toList();
    _current = null;
    api.invalidate();
    playback.choices.clear();
    await store.save({'users': [for (final u in _users) _userJson(u)], 'userId': null});
  }

  @override
  Future<List<Profile>> profiles() async => _users.length > 1 ? _users.map(_profileOf).toList() : [];

  @override
  String? lastProfile() => _current?.id ?? _savedUser;

  @override
  Future<Profile> useAccount() async {
    final only = _users.firstOrNull;
    if (only == null) throw Exception(_t('start.noUser'));
    return _use(only);
  }

  @override
  Future<Profile?> resume(bool auto) async {
    final last = _users.where((u) => u.id == (_current?.id ?? _savedUser)).firstOrNull;
    final run = await runId();
    if (last == null || !(auto || _savedRun == run || _current?.id == last.id)) return null;
    return _use(last);
  }

  @override
  Future<Profile> pick(Profile profile, [String? pin]) async {
    final user = _users.where((u) => u.id == profile.id).firstOrNull;
    if (user == null || !await _valid(user)) throw Exception(_t('start.signedOut', {'user': profile.name}));
    return _use(user);
  }

  @override
  Future<List<ServerChoice>> servers() async => _server == null ? [] : [ServerChoice(id: _server!.id, name: _server!.name)];

  @override
  String? savedServer() => _server?.id;

  @override
  Future<void> saveServer(String id) async {}

  @override
  Future<Provider> connect(String id) async {
    final server = _server, user = _current;
    if (server == null || user == null) throw Exception(_t('start.serverGone'));
    return JellyfinProvider(Server(server.address, server.id, server.name, user.id, user.token), _t);
  }
}

class _Address implements AddressStep {
  _Address(this._a);
  final _JellyfinAccount _a;

  @override
  bool known() => _a._server != null;

  @override
  Future<void> set(String text) async {
    if (!await _a._reach(addressCandidates(text, 8096))) throw Exception(_a._t('address.notFound', {'address': text.trim()}));
  }

  @override
  Future<void> choose(FoundServer found) async {
    if (!await _a._reach(found.addresses, found.id)) throw Exception(_a._t('start.notAnswering', {'server': found.name}));
  }

  @override
  Stream<FoundServer> find() => discovery.find();
}

class _Password implements PasswordStep {
  _Password(this._a);
  final _JellyfinAccount _a;

  @override
  Future<List<Profile>> users() async {
    final at = _a._server!.address;
    try {
      final list = await request(at, '/Users/Public') as List? ?? const [];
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
      _a._added(await request(_a._server!.address, '/Users/AuthenticateByName', method: 'POST', body: {'Username': name, 'Pw': password}) as Map);
}
