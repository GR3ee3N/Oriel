// Sign in through plex.tv/link and select Plex Home profiles. Authorizing
// the TV's four-character code yields an account token, saved in the store.
// It switches profiles; each profile's token reaches Plex servers.

import 'package:oriel_media/oriel_media.dart';

import 'client.dart';

class Pin {
  Pin(this.id, this.code, this.lifetime) : _clock = Stopwatch()..start();
  final int id;
  final String code;
  final Duration lifetime;
  final Stopwatch _clock;

  Duration get remaining => lifetime - _clock.elapsed;
}

Future<Pin> createPin(ClientConfig client, {Cancel? cancel}) async {
  final pin = await client.plexTv('/api/v2/pins', method: 'POST', params: {'strong': false}, cancel: cancel);
  return Pin(pin['id'] as int, pin['code'] as String, Duration(seconds: (pin['expiresIn'] as num).toInt()));
}

/// The account token after authorization, or null while waiting.
Future<String?> checkPin(ClientConfig client, Pin pin, {Cancel? cancel}) async {
  final r = await client.plexTv('/api/v2/pins/${pin.id}', params: {'code': pin.code}, cancel: cancel);
  final token = r['authToken'] as String?;
  return token == null || token.isEmpty ? null : token;
}

/// Account or profile from /api/v2/user or a profile switch.
class User {
  User.fromJson(Map<String, dynamic> j)
      : uuid = j['uuid'] as String,
        title = j['title'] as String? ?? '',
        thumb = j['thumb'] as String?,
        authToken = j['authToken'] as String,
        home = j['home'] == true;
  final String uuid, title, authToken;
  final String? thumb;
  final bool home;
}

/// Plex Home profile from /api/v2/home/users.
class HomeUser {
  HomeUser.fromJson(Map<String, dynamic> j)
      : uuid = j['uuid'] as String,
        title = j['title'] as String? ?? '',
        thumb = j['thumb'] as String?,
        protected = j['protected'] == true;
  final String uuid, title;
  final String? thumb;
  final bool protected;
}

/// Resolve a token to its account or profile; null on HTTP 401.
Future<User?> whoAmI(ClientConfig client, String token, {Cancel? cancel}) async {
  try {
    return User.fromJson((await client.plexTv('/api/v2/user', token: token, cancel: cancel) as Map).cast());
  } on PlexError catch (e) {
    if (e.status == 401) return null;
    rethrow;
  }
}

Future<List<HomeUser>> homeUsers(ClientConfig client, String accountToken) async {
  final r = await client.plexTv('/api/v2/home/users', token: accountToken);
  return [for (final u in r['users'] as List) HomeUser.fromJson((u as Map).cast())];
}

/// Switch Plex Home profiles, passing [pin] for protected profiles. A wrong
/// PIN throws PlexError with HTTP 401 or 403.
Future<User> switchUser(ClientConfig client, String accountToken, HomeUser user, String? pin) async =>
    User.fromJson((await client.plexTv('/api/v2/home/users/${user.uuid}/switch', method: 'POST', token: accountToken, params: {'pin': pin}) as Map).cast());
