// A tofa.tv account as an Account: cloud-first OAuth device sign-in on
// api.tofa.tv, automatic server discovery and connection racing, and
// per-server managed profiles with PIN verification.
//
// Because Tofa profiles live on each media server rather than on the cloud,
// this account implements [ServerProfilesStep] so the session selects and
// reaches a server before listing or picking its profiles.

import 'dart:math';

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'client.dart';
import 'discovery.dart' as discovery;
import 'provider.dart';

const tofaServer = ServerKind('Tofa', online: true);

const _deviceGrantType = 'urn:ietf:params:oauth:grant-type:device_code';

typedef _SavedTokens = ({String access, String refresh});
typedef _SavedProfile = ({String? userId, String? userRun, String? profileToken});

String _spaced(String code) {
  final clean = code.replaceAll('-', '').replaceAll(' ', '');
  return clean.length == 8 ? '${clean.substring(0, 4)} ${clean.substring(4)}' : code;
}

/// The Tofa account; [text] gives the interface's sentences.
Future<Account> tofaAccount({
  required String clientId,
  required String productName,
  required String appVersion,
  required Text text,
  String cloudUrl = defaultCloudUrl,
  Store? settings,
  Future<String> Function() currentRun = runId,
}) async {
  final client = ClientConfig(deviceId: clientId, product: productName, version: appVersion, cloudUrl: cloudUrl);
  final storage = settings ?? store;
  final saved = await storage.load();
  final cloud = saved['tofaCloud'] as Map?;
  final serverTokens = <String, _SavedTokens>{};
  if (saved['tofaServers'] case final Map raw) {
    for (final e in raw.entries) {
      if (e.key is String && e.value is Map) {
        final m = e.value as Map;
        if (m['access'] is String && m['refresh'] is String) {
          serverTokens[e.key as String] = (access: m['access'] as String, refresh: m['refresh'] as String);
        }
      }
    }
  }
  final profiles = <String, _SavedProfile>{};
  if (saved['tofaProfiles'] case final Map raw) {
    for (final e in raw.entries) {
      if (e.key is String && e.value is Map) {
        final m = e.value as Map;
        profiles[e.key as String] = (
          userId: m['userId'] as String?,
          userRun: m['userRun'] as String?,
          profileToken: m['profileToken'] as String?,
        );
      }
    }
  }
  return _TofaAccount(
    client,
    text,
    cloud != null && cloud['access'] is String && cloud['refresh'] is String
        ? (access: cloud['access'] as String, refresh: cloud['refresh'] as String)
        : null,
    serverTokens,
    profiles,
    saved['serverId'] as String?,
    storage,
    currentRun,
  );
}

class _TofaAccount implements Account {
  _TofaAccount(
    this._client,
    this._t,
    _SavedTokens? cloudTokens,
    this._savedServerTokens,
    this._savedProfiles,
    this._savedServerId,
    this._store,
    this._run,
  ) {
    if (cloudTokens != null) {
      _cloud = CloudSession(cloudTokens.access, cloudTokens.refresh, _keepCloud, client: _client);
    }
  }

  final ClientConfig _client;
  final Text _t;
  final Map<String, _SavedTokens> _savedServerTokens;
  final Map<String, _SavedProfile> _savedProfiles;
  final Store _store;
  final Future<String> Function() _run;
  final TrackChoices _choices = TrackChoices();

  CloudSession? _cloud;
  String? _savedServerId;
  List<discovery.ServerEntry> _servers = [];
  final Map<String, ServerSession> _sessions = {};

  /// Servers that answered, by id, ready to be selected.
  final Map<String, Server> _reached = {};

  /// Server used for profile listing/picking (may differ from
  /// [_connected] while the user is switching servers).
  Server? _selected;

  /// Server backing the active [TofaProvider].
  Server? _connected;
  List<Json> _profiles = [];
  Profile? _current;
  String? _currentProfileToken;
  TofaProvider? _provider;

  @override
  AddressStep? get address => null;

  @override
  PasswordStep? get password => null;

  @override
  late final ServerProfilesStep serverProfiles = _ServerProfiles(this);

  @override
  bool get addsProfiles => false;

  Future<void> _keepCloud(CloudSession session) async {
    if (identical(session, _cloud)) {
      await _store.save({'tofaCloud': {'access': session.access, 'refresh': session.refresh}});
    }
  }

  Future<void> _keepServerSession(ServerSession session) async {
    _savedServerTokens[session.serverId] = (access: session.access, refresh: session.refresh);
    await _store.save({
      'tofaServers': {
        for (final e in _savedServerTokens.entries) e.key: {'access': e.value.access, 'refresh': e.value.refresh},
      },
    });
  }

  Future<void> _keepProfile(String serverId, _SavedProfile p) async {
    _savedProfiles[serverId] = p;
    await _store.save({
      'tofaProfiles': {
        for (final e in _savedProfiles.entries)
          e.key: {'userId': e.value.userId, 'userRun': e.value.userRun, 'profileToken': e.value.profileToken},
      },
    });
  }

  Future<ServerSession> _sessionFor(String serverId) async {
    final existing = _sessions[serverId];
    if (existing != null) return existing;
    final cloud = _cloud;
    if (cloud == null) throw SessionMessage(_t('start.serverGone'));
    final saved = _savedServerTokens[serverId];
    if (saved != null) {
      return _sessions[serverId] = ServerSession(serverId, saved.access, saved.refresh, cloud, _keepServerSession, client: _client);
    }
    final pair = await cloud.call('/servers/$serverId/server-session', method: 'POST') as Map;
    final s = ServerSession(
      serverId,
      pair['access_token'] as String,
      pair['refresh_token'] as String,
      cloud,
      _keepServerSession,
      client: _client,
    );
    await _keepServerSession(s);
    return _sessions[serverId] = s;
  }

  Server _requireSelected() => _selected ?? (throw SessionMessage(_t('start.serverGone')));

  Profile _profileOf(Json p, Server at) {
    final photo = p['avatar_image_url'] as String?;
    return Profile(
      id: p['id'] as String,
      name: p['name'] as String? ?? '',
      photo: photo != null && photo.isNotEmpty ? at.url(photo) : null,
      protected: p['is_locked'] == true,
    );
  }

  Future<List<Json>> _fetchPeople(Server at) async {
    final raw = await at.get('/profiles');
    final people = jsonList(raw is Map ? raw['items'] ?? raw['profiles'] : raw);
    // Another server may have been selected while this one was answering.
    if (identical(at, _selected)) _profiles = people;
    return people;
  }

  Future<List<Json>> _people(Server at) async => _profiles.isEmpty ? await _fetchPeople(at) : _profiles;

  Future<Profile> _use(Server at, Profile profile, [String? token]) async {
    if (_current?.id != profile.id || _connected?.id != at.id) {
      _provider?.invalidate();
      _choices.clear();
    }
    final run = await _run();
    await _keepProfile(at.id, (userId: profile.id, userRun: run, profileToken: token));
    _current = profile;
    _currentProfileToken = token;
    return profile;
  }

  @override
  Future<bool> restore() async {
    final cloud = _cloud;
    if (cloud == null) return false;
    try {
      await cloud.get('/v1/me');
      return true;
    } on ServerError catch (e) {
      if (e.status != 401) rethrow;
      await signOut();
      return false;
    }
  }

  @override
  Future<void> signIn(void Function(SignInCode code) show, Cancel cancel) async {
    while (!cancel.cancelled) {
      Map start;
      try {
        start = await _client.cloudRequest(
          '/device/code',
          method: 'POST',
          body: {'client_name': '${_client.product} on Kodi', 'client_type': 'kodi'},
          cancel: cancel,
        ) as Map;
      } on HttpCancelledException {
        return;
      }
      if (cancel.cancelled) return;
      final userCode = start['user_code'] as String;
      final uri = start['verification_uri'] as String? ?? 'https://app.tofa.tv/link';
      show(SignInCode(
        code: _spaced(userCode),
        title: _t('start.signInTo', {'server': tofaServer.name}),
        hint: _t('start.deviceCodeHint', {'url': uri}),
      ));
      final ttl = Duration(seconds: jsonInt(start['expires_in']) ?? 600);
      final clock = Stopwatch()..start();
      var interval = max(1, jsonInt(start['interval']) ?? 5);
      while (!cancel.cancelled && clock.elapsed < ttl) {
        await cancel.wait(Duration(seconds: interval));
        if (cancel.cancelled) return;
        Map token;
        try {
          token = await _client.cloudRequest(
            '/device/token',
            method: 'POST',
            form: {'grant_type': _deviceGrantType, 'device_code': start['device_code'] as String},
            cancel: cancel,
          ) as Map;
        } on HttpCancelledException {
          return;
        } on Offline {
          continue;
        } on TofaError catch (e) {
          if (e.code == 'authorization_pending') continue;
          if (e.code == 'slow_down') {
            interval += 5;
            continue;
          }
          if (e.code == 'expired_token' || e.code == 'access_denied' || e.code == 'invalid_grant' || e.status == 404 || e.status == 410) {
            break;
          }
          if (e.status == 429 || e.status >= 500) continue;
          rethrow;
        }
        if (cancel.cancelled) return;
        final access = token['access_token'] as String?;
        final refresh = token['refresh_token'] as String?;
        if (access == null || refresh == null) break;
        _cloud = CloudSession(access, refresh, _keepCloud, client: _client);
        await _keepCloud(_cloud!);
        return;
      }
    }
  }

  @override
  Future<void> signOut() async {
    final cloud = _cloud;
    if (cloud != null) {
      try {
        await cloud.call('/auth/logout', method: 'POST');
      } catch (_) {}
    }
    _provider?.invalidate();
    _provider = null;
    for (final s in _sessions.values) {
      s.updateMedia = null;
    }
    _sessions.clear();
    _savedServerTokens.clear();
    _savedProfiles.clear();
    _servers = [];
    _reached.clear();
    _selected = null;
    _connected = null;
    _profiles = [];
    _current = null;
    _currentProfileToken = null;
    _savedServerId = null;
    _cloud = null;
    _choices.clear();
    await _store.save({
      'tofaCloud': null,
      'tofaServers': null,
      'tofaProfiles': null,
      'serverId': null,
    });
  }

  @override
  Future<List<Profile>> profiles() async {
    final at = _requireSelected();
    final list = [for (final p in await _fetchPeople(at)) _profileOf(p, at)];
    return list.length > 1 || list.any((p) => p.protected) ? list : [];
  }

  @override
  String? lastProfile() {
    final at = _selected;
    if (at == null) return _current?.id;
    return _savedProfiles[at.id]?.userId ?? _current?.id;
  }

  @override
  Future<Profile> useAccount() async {
    final at = _requireSelected();
    final list = await _people(at);
    final only = list.where((p) => p['is_primary'] == true).firstOrNull ?? list.firstOrNull;
    if (only == null) {
      // Fallback for servers that return no explicit profiles yet.
      return _use(at, Profile(id: 'default', name: at.name));
    }
    return _use(at, _profileOf(only, at));
  }

  @override
  Future<Profile?> resume(bool auto) async {
    final at = _selected;
    if (at == null) return null;
    final saved = _savedProfiles[at.id];
    final id = saved?.userId;
    if (id == null || !(auto || saved?.userRun == await _run())) return null;
    final last = (await _people(at)).where((p) => p['id'] == id).firstOrNull;
    if (last == null) return null;
    final profile = _profileOf(last, at);
    if (!profile.protected) return _use(at, profile);
    final token = saved?.profileToken;
    if (token == null || token.isEmpty) return null;
    // Verify the cached PIN token still unlocks this profile on the server.
    final probe = Server(at.address, at.id, at.name, at.session, local: at.local, profile: id, profileToken: token, client: _client);
    try {
      await probe.get('/libraries');
    } on TofaError catch (e) {
      if (e.status != 401 && e.status != 403) rethrow;
      await _keepProfile(at.id, (userId: id, userRun: saved?.userRun, profileToken: null));
      return null;
    }
    return _use(at, profile, token);
  }

  @override
  Future<Profile> pick(Profile profile, [String? pin]) async {
    final at = _requireSelected();
    String? token;
    if (profile.protected) {
      if (pin == null) throw const ServerError(401, 'a PIN is needed');
      Map check;
      try {
        check = await at.send(
          'POST',
          '/profiles/${profile.id}/verify-pin',
          body: {'pin': pin, 'remember_device': true},
          retryAuth: false,
        ) as Map;
      } on TofaError catch (e) {
        if (e.status == 429) throw SessionMessage(_t('start.pinLocked', {'user': profile.name}));
        rethrow;
      }
      token = check['profile_token'] as String?;
      if (token == null || token.isEmpty) throw const ServerError(401, 'wrong PIN');
    }
    return _use(at, profile, token);
  }

  @override
  Future<List<ServerChoice>> servers() async {
    final cloud = _cloud;
    if (cloud == null) return const [];
    _servers = await discovery.listServers(cloud);
    return [for (final s in _servers) ServerChoice(id: s.id, name: s.name, owner: s.owned ? null : 'Shared')];
  }

  @override
  String? savedServer() => _savedServerId;

  @override
  Future<void> saveServer(String id) async {
    if (_savedServerId == id) return;
    _savedServerId = id;
    await _store.save({'serverId': id});
  }

  Future<void> _reach(String id) async {
    final cloud = _cloud;
    final entry = _servers.where((s) => s.id == id).firstOrNull;
    if (cloud == null || entry == null) throw SessionMessage(_t('start.serverGone'));
    final session = await _sessionFor(id);
    _reached[id] = await discovery.connect(cloud, entry, session);
  }

  void _select(String id) {
    _selected = _reached[id] ?? (throw SessionMessage(_t('start.serverGone')));
    _profiles = [];
  }

  void _revert() {
    if (_connected != null) {
      _selected = _connected;
      _profiles = [];
    }
  }

  @override
  Future<Provider> connect(String id) async {
    final current = _current;
    if (current == null) throw SessionMessage(_t('start.serverGone'));
    if (_selected?.id != id) {
      await _reach(id);
      _select(id);
    }
    final reached = _requireSelected();
    final serverId = reached.id;
    final profileId = current.id == 'default' ? null : current.id;
    final active = Server(
      reached.address,
      serverId,
      reached.name,
      reached.session,
      local: reached.local,
      profile: profileId,
      profileToken: _currentProfileToken,
      onProfileTokenRotated: (rotated) async {
        _currentProfileToken = rotated;
        final prev = _savedProfiles[serverId];
        await _keepProfile(serverId, (userId: prev?.userId ?? current.id, userRun: prev?.userRun, profileToken: rotated));
      },
      client: _client,
    );
    _connected = active;
    _selected = active;
    return _provider = TofaProvider(active, _t, choices: _choices);
  }

  @override
  void dispose() => _client.dispose();
}

class _ServerProfiles implements ServerProfilesStep {
  _ServerProfiles(this._a);
  final _TofaAccount _a;

  @override
  Future<void> reach(String id) => _a._reach(id);

  @override
  void select(String id) => _a._select(id);

  @override
  void revert() => _a._revert();
}
