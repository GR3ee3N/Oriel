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

/// An image and its optional ThumbHash.
ArtRef? art(Object? url, [Object? hash]) =>
    url is String && url.isNotEmpty ? ArtRef(url, hash: hash is String && hash.isNotEmpty ? hash : null) : null;

/// The image at its signed width; [blur] draws the ThumbHash directly.
ImageSource? imageSource(Server server, ArtRef ref, {bool blur = false}) =>
    blur ? blurImage(ref.hash) : UrlImage(server.url(ref.path));
