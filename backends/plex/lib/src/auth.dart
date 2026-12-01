// Sign in through plex.tv/link and select Plex Home profiles. Authorizing
// the TV's four-character code yields an account token, saved in the store.
// It switches profiles; each profile's token reaches Plex servers.

import 'client.dart';

class Pin {
  Pin(this.id, this.code, this.expiresAt);
  final int id;
  final String code;
  final DateTime expiresAt;
}

Future<Pin> createPin() async {
  final pin = await plexTv('/api/v2/pins', method: 'POST', params: {'strong': false});
  return Pin(pin['id'] as int, pin['code'] as String, DateTime.now().add(Duration(seconds: pin['expiresIn'] as int)));
}

/// The account token after authorization, or null while waiting.
Future<String?> checkPin(Pin pin) async {
  final r = await plexTv('/api/v2/pins/${pin.id}', params: {'code': pin.code});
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
Future<User?> whoAmI(String token) async {
  try {
    return User.fromJson((await plexTv('/api/v2/user', token: token) as Map).cast());
  } on PlexError catch (e) {
    if (e.status == 401) return null;
    rethrow;
  }
}

Future<List<HomeUser>> homeUsers(String accountToken) async {
  final r = await plexTv('/api/v2/home/users', token: accountToken);
  return [for (final u in r['users'] as List) HomeUser.fromJson((u as Map).cast())];
}

/// Switch Plex Home profiles, passing [pin] for protected profiles. A wrong
/// PIN throws PlexError with HTTP 401 or 403.
Future<User> switchUser(String accountToken, HomeUser user, String? pin) async =>
    User.fromJson((await plexTv('/api/v2/home/users/${user.uuid}/switch', method: 'POST', token: accountToken, params: {'pin': pin}) as Map).cast());
