// Silo requests the provider makes, kept briefly in the shared cache, and
// image URLs. Silo signs each image URL when it answers, at a width chosen
// per kind of image, so every listing asks for the widths the screens draw.

import 'dart:convert';

import 'package:oriel_media/oriel_media.dart';

import 'client.dart';
import 'thumbhash.dart';

final _cache = ReplyCache();

/// Drop cached replies, after changes such as playback or watched state.
void invalidate() => _cache.clear();

/// Widths in pixels for each kind of image, as the screens draw them:
/// posters on tiles, backdrops full screen, logos in the hero.
const widths = {'poster_width': 400, 'backdrop_width': 1920, 'logo_width': 800, 'still_width': 480, 'photo_width': 300};

String _key(Server server, String path, Params params) => '${server.id}/${server.auth.profile ?? ''}$path?${jsonEncode(params)}';

/// A GET for the current profile, from the cache when it's fresh.
Future<dynamic> get(Server server, String path, [Params params = const {}]) => _cache.cached(_key(server, path, params), () => server.get(path, params));

/// A POST that only reads, such as a catalog query, from the cache when it's fresh.
Future<dynamic> query(Server server, String path, Object body, [Params params = const {}]) =>
    _cache.cached('${_key(server, path, params)}#${jsonEncode(body)}', () => server.send('POST', path, body: body, params: params));

/// An image and its ThumbHash, as one ArtRef. URLs hold no spaces.
ArtRef? art(Object? url, [Object? hash]) => url is String && url.isNotEmpty ? (hash is String && hash.isNotEmpty ? '$url $hash' : url) : null;

/// Images this small, such as the backdrop's brightness probe, come from the
/// ThumbHash, which needs no request.
const _tiny = 64;

/// The image at its signed width; the interface scales it to w×h. [blur]
/// draws the ThumbHash instead.
String imageUrl(Server server, ArtRef ref, int w, int h, {bool blur = false}) {
  final space = ref.indexOf(' ');
  final url = space < 0 ? ref : ref.substring(0, space);
  final hash = space < 0 ? null : ref.substring(space + 1);
  return blur || (hash != null && w <= _tiny && h <= _tiny) ? blurred(hash) : server.url(url);
}
