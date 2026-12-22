// A Silo server's household as an Account. The user picks a server found on
// the network or types its address, then signs the box in by approving the
// code shown on another device signed in to the server, or with a user name
// and password. One sign-in covers the household: its profiles are the
// people to pick from. The box saves the last profile and its unlock token.

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'client.dart';
import 'discovery.dart' as discovery;
import 'provider.dart';

typedef _Saved = ({String address, String id, String name});
typedef _Tokens = ({String access, String refresh});

final _nonDigits = RegExp(r'\D');

/// "3531-3317" or "35313317" as "3531 3317": a space lets the code break
/// across lines.
String _spaced(String code) {
  final digits = code.replaceAll(_nonDigits, '');
  return digits.length == 8 ? '${digits.substring(0, 4)} ${digits.substring(4)}' : code;
}

const _port = 8090;

const siloServer = ServerKind('Silo', port: _port);

/// The Silo account; [text] gives the interface's sentences.
Future<Account> siloAccount({required String clientId, required String productName, required String appVersion, required Text text, Store? settings, Future<String> Function() currentRun = runId}) async {
  final client = ClientConfig(deviceId: clientId, product: productName, version: appVersion);
  final storage = settings ?? store;
  final saved = await storage.load();
  final s = saved['server'] as Map?, t = saved['silo'] as Map?;
  return _SiloAccount(
    client,
    text,
    s == null ? null : (address: s['address'] as String, id: s['id'] as String, name: s['name'] as String),
    t == null ? null : (access: t['access'] as String, refresh: t['refresh'] as String),
    saved['userId'] as String?,
    saved['userRun'] as String?,
    saved['profileToken'] as String?,
    storage,
    currentRun,
  );
}

class _SiloAccount implements Account {
  _SiloAccount(this._client, this._t, this._server, _Tokens? tokens, this._savedUser, this._savedRun, this._profileToken, this._store, this._run) {
    if (tokens != null) _login = Login(tokens.access, tokens.refresh, _keepTokens, client: _client);
  }

  final ClientConfig _client;
  final Text _t;
  final TrackChoices _choices = TrackChoices();
  _Saved? _server;
  Login? _login;
  String? _savedUser, _savedRun, _profileToken;
  final Store _store;
  final Future<String> Function() _run;
  Profile? _current;
  List<Json> _household = [];
  SiloProvider? _provider;

  @override
  late final AddressStep address = _Address(this);

  @override
  late final PasswordStep password = _Password(this);

  @override
  ServerProfilesStep? get serverProfiles => null;

  @override
  bool get addsProfiles => false;

  Future<void> _keepTokens(Login login) async {
    if (identical(login, _login)) await _store.save({'silo': {'access': login.access, 'refresh': login.refresh}});
  }

  /// The signed-in server, acting as [profile] when given.
  Server _signedIn([String? profile]) {
    final server = _server, login = _login;
    if (server == null || login == null) throw SessionMessage(_t('start.serverGone'));
    return Server(server.address, server.id, server.name, login, profile: profile, profileToken: profile != null && profile == _savedUser ? _profileToken : null, client: _client);
  }

  Profile _profileOf(Json p, Server at) => Profile(
        id: p['id'] as String,
        name: p['name'] as String? ?? '',
        photo: p['avatar_url'] is String && (p['avatar_url'] as String).isNotEmpty ? at.url(p['avatar_url'] as String) : null,
        protected: p['has_pin'] == true,
      );

  Future<List<Profile>> _listProfiles() async {
    final at = _signedIn();
    _household = [for (final p in ((await at.get('/profiles')) as Map)['items'] as List) p as Json];
    return [for (final p in _household) _profileOf(p, at)];
  }

  Future<List<Json>> _people() async {
    if (_household.isEmpty) await _listProfiles();
    return _household;
  }

  Future<Profile> _use(Profile profile, [String? token]) async {
    if (_current?.id != profile.id) {
      _login?.updateMedia = null;
      _provider?.invalidate();
      _choices.clear();
    }
    final run = await _run();
    await _store.save({'userId': profile.id, 'userRun': run, 'profileToken': token});
    _current = profile;
    _savedUser = profile.id;
    _savedRun = run;
    _profileToken = token;
    return profile;
  }

  Future<void> _setLogin(Login? login, {String? profile, String? token}) async {
    _login?.updateMedia = null;
    _provider?.invalidate();
    _provider = null;
    _choices.clear();
    _login = login;
    _current = null;
    _household = [];
    _savedRun = null;
    _savedUser = profile;
    _profileToken = token;
    await _store.save({
      'silo': login == null ? null : {'access': login.access, 'refresh': login.refresh},
      'userId': profile, 'userRun': null, 'profileToken': token,
    });
  }

  Future<void> _added(Map pair, {String? profile, String? token}) =>
      _setLogin(Login(pair['access_token'] as String, pair['refresh_token'] as String, _keepTokens, client: _client), profile: profile, token: token);

  /// Keep the first address that answers as a Silo server, as server [id]
  /// when given; whether one did.
  Future<bool> _reach(List<String> addresses, [String? id]) async {
    debug('discovery: probing ${addresses.join(', ')}');
    for (final address in addresses) {
      Map? identity;
      try {
        identity = await _client.request(address, '/system/identity', timeout: const Duration(seconds: 5)) as Map?;
      } catch (e) {
        debug('discovery: probe $address failed: $e');
        continue;
      }
      final found = identity?['server_id'];
      if (found is! String || found.isEmpty || (id != null && found != id)) {
        debug('discovery: probe $address did not match server');
        continue;
      }
      Map? branding;
      try {
        branding = await _client.request(address, '/theme/branding', timeout: const Duration(seconds: 5)) as Map?;
      } catch (_) {}
      if (_server?.id != found) await _setLogin(null);
      final name = branding?['server_name'];
      _server = (address: address, id: found, name: name is String && name.isNotEmpty ? name : Uri.parse(address).host);
      debug('discovery: chose $address (${_server!.name})');
      await _store.save({'server': {'address': address, 'id': found, 'name': _server!.name}});
      return true;
    }
    return false;
  }

  @override
  Future<bool> restore() async {
    if (_server == null || _login == null) return false;
    try {
      await _signedIn().get('/account/me');
      return true;
    } on ServerError catch (e) {
      if (e.status != 401) rethrow;
      await _setLogin(null);
      return false;
    }
  }

  @override
  Future<void> signIn(void Function(SignInCode code) show, Cancel cancel) async {
    final at = _server!;
    final title = _t('start.signInTo', {'server': at.name});
    while (!cancel.cancelled) {
      Map start;
      try {
        start = await _client.request(at.address, '/auth/device/start', method: 'POST', body: {'device_name': '${_client.product} on Kodi', 'device_platform': 'kodi'}, cancel: cancel) as Map;
      } on HttpCancelledException {
        return;
      } on SiloError {
        if (!cancel.cancelled) show(SignInCode(code: '', title: title, hint: ''));
        return cancel.whenCancelled;
      }
      if (cancel.cancelled) return;
      show(SignInCode(
        code: _spaced(start['user_code'] as String),
        title: title,
        hint: _t('start.deviceCodeHint', {'url': start['verification_uri'] as String}),
      ));
      final ttl = Duration(seconds: (start['expires_in'] as num).toInt());
      final clock = Stopwatch()..start();
      var interval = (start['interval'] as num).toInt();
      if (interval < 1) interval = 1;
      var approved = false;
      var gone = false;
      try {
        while (!cancel.cancelled && clock.elapsed < ttl) {
          await cancel.wait(Duration(seconds: interval));
          if (cancel.cancelled) return;
          Map poll;
          try {
            poll = await _client.request(at.address, '/auth/device/poll', method: 'POST', body: {'device_code': start['device_code']}, cancel: cancel) as Map;
          } on HttpCancelledException {
            return;
          } on Offline {
            continue;
          } on SiloError catch (e) {
            // The server forgets an expired or used code; start a new one.
            if (e.status == 404 || e.status == 410) {
              gone = true;
              break;
            }
            if (e.status == 429 || e.status >= 500) continue;
            rethrow;
          }
          if (cancel.cancelled) return;
          final after = (poll['poll_after'] as num?)?.toInt() ?? 0;
          interval = after > 0 ? after : interval;
          if (interval < 1) interval = 1;
          if (poll['status'] == 'approved' && poll['tokens'] is Map) {
            approved = true;
            await _added(poll['tokens'] as Map, profile: poll['profile_id'] as String?, token: poll['profile_token'] as String?);
            return;
          }
          // A refused, used or expired code gets a new one.
          if (poll['status'] != 'pending') break;
        }
      } finally {
        if (!approved && !gone) {
          try {
            await _client.request(at.address, '/auth/device/cancel', method: 'POST', body: {'device_code': start['device_code']}, timeout: const Duration(seconds: 5));
          } catch (_) {}
        }
      }
    }
  }

  @override
  Future<void> signOut() async {
    if (_login != null) {
      try {
        await _signedIn().send('POST', '/auth/logout');
      } catch (_) {}
    }
    await _setLogin(null);
  }

  @override
  Future<List<Profile>> profiles() async {
    final list = await _listProfiles();
    return list.length > 1 || list.any((p) => p.protected) ? list : [];
  }

  @override
  String? lastProfile() => _current?.id ?? _savedUser;

  @override
  Future<Profile> useAccount() async {
    final list = await _people();
    final only = list.where((p) => p['is_primary'] == true).firstOrNull ?? list.firstOrNull;
    if (only == null) throw SessionMessage(_t('start.noUser'));
    return _use(_profileOf(only, _signedIn()));
  }

  @override
  Future<Profile?> resume(bool auto) async {
    final id = _savedUser;
    if (id == null || !(auto || _savedRun == await _run())) return null;
    final last = (await _people()).where((p) => p['id'] == id).firstOrNull;
    if (last == null) return null;
    final profile = _profileOf(last, _signedIn());
    if (!profile.protected) return _use(profile);
    if (_profileToken == null || _profileToken!.isEmpty) return null;
    try {
      await _signedIn(id).get('/user/libraries');
    } on SiloError catch (e) {
      if (e.type != 'profile_verification_required') rethrow;
      _profileToken = null;
      await _store.save({'profileToken': null});
      return null;
    }
    return _use(profile, _profileToken);
  }

  @override
  Future<Profile> pick(Profile profile, [String? pin]) async {
    String? token;
    if (profile.protected) {
      if (pin == null) throw const ServerError(401, 'a PIN is needed');
      Map check;
      try {
        check = await _signedIn().send('POST', '/profiles/${profile.id}/verify-pin', body: {'pin': pin}) as Map;
      } on SiloError catch (e) {
        // A locked profile answers 429 until the lock ends.
        if (e.status == 429) throw SessionMessage(_t('start.pinLocked', {'user': profile.name}));
        rethrow;
      }
      if (check['valid'] != true) throw const ServerError(401, 'wrong PIN');
      token = check['profile_token'] as String?;
      if (token == null || token.isEmpty) throw SessionMessage(_t('start.pinFailed'));
    }
    return _use(profile, token);
  }

  @override
  Future<List<ServerChoice>> servers() async => _server == null ? [] : [ServerChoice(id: _server!.id, name: _server!.name)];

  @override
  String? savedServer() => _server?.id;

  @override
  Future<void> saveServer(String id) async {}

  @override
  Future<Provider> connect(String id) async {
    final current = _current;
    if (_server == null || _login == null || current == null) throw SessionMessage(_t('start.serverGone'));
    return _provider = SiloProvider(_signedIn(current.id), _t, choices: _choices);
  }

  @override
  void dispose() => _client.dispose();
}

class _Address implements AddressStep {
  _Address(this._a);
  final _SiloAccount _a;

  @override
  bool known() => _a._server != null;

  @override
  bool get optional => false;

  @override
  Future<void> clear() async {}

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
  final _SiloAccount _a;

  // Silo lists no users before sign-in.
  @override
  Future<List<Profile>> users() async => [];

  @override
  Future<void> signIn(String name, String password) async =>
      _a._added(await _a._client.request(_a._server!.address, '/auth/login', method: 'POST', body: {'username': name, 'password': password}) as Map);
}
