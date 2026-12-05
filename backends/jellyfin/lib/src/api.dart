// Jellyfin requests the provider makes, kept briefly in the shared cache,
// and image URLs. Lists ask for few fields; details ask for files, tracks,
// people and chapters.

import 'dart:convert';

import 'package:oriel_media/oriel_media.dart';

import 'client.dart';

final _cache = ReplyCache();

/// Drop cached replies, after changes such as playback or watched state.
void invalidate() => _cache.clear();

/// Fields for tiles & rows: images, counts and what the hero shows.
const list = 'ImageBlurHashes,ChildCount,RecursiveItemCount,Overview,Genres';

/// Fields for a detail page.
const detail = '$list,People,Studios,Taglines,MediaSources,MediaStreams,Chapters,Trickplay';

/// Cache a composite result under [key] in the shared reply cache.
Future<T> cached<T>(String key, Future<T> Function() load) => _cache.cached(key, load);

/// A GET for the signed-in user, from the cache when it's fresh.
Future<dynamic> get(Server server, String path, [Params params = const {}]) {
  final query = {'userId': server.userId, ...params}..removeWhere((_, v) => v == null);
  return _cache.cached('${server.id}/${server.userId}$path?${jsonEncode(query)}', () => server.get(path, query));
}

/// An image at w×h. [logo] keeps a logo's shape and transparency inside
/// the size; [blur] hides a spoiler. Jellyfin serves images without a token.
/// Refs read "itemId/Type/tag", or "itemId/Chapter/index/tag".
ImageSource imageSource(Server server, ArtRef ref, int w, int h, {bool blur = false, bool logo = false}) {
  final parts = ref.path.split('/');
  final index = parts.length == 4 ? '/${parts[2]}' : '';
  return UrlImage(withParams('${server.address}/Items/${parts[0]}/Images/${parts[1]}$index', {
    'tag': parts.last,
    if (logo) ...{'maxWidth': w, 'maxHeight': h} else ...{'fillWidth': w, 'fillHeight': h},
    'quality': 90,
    if (blur) 'blur': 30,
  }).toString());
}
