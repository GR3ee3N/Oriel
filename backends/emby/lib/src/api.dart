// Emby requests the provider makes, kept briefly in the server's cache, and
// image URLs. Lists ask for what tiles and the hero show; a single item
// arrives with everything.

import 'dart:convert';

import 'package:oriel_kodi/oriel_kodi.dart' show withQueryParams;
import 'package:oriel_media/oriel_media.dart';

import 'client.dart';

/// Fields for tiles & rows, which Emby leaves out unless asked.
const list = 'ChildCount,RecursiveItemCount,Overview,Genres,Taglines,ProductionYear,PremiereDate,CommunityRating,CriticRating,OfficialRating';

/// Cache a composite result under [key] in [server]'s reply cache.
Future<T> cached<T>(Server server, String key, Future<T> Function() load) => server.cache.cached(key, load);

/// A GET for the signed-in user, from the cache when it's fresh.
Future<dynamic> get(Server server, String path, [Params params = const {}]) {
  final query = {'UserId': server.userId, ...params}..removeWhere((_, v) => v == null);
  return server.cache.cached('${server.id}/${server.userId}$path?${jsonEncode(query)}', () => server.get(path, query));
}

/// An image to fill w×h. [logo] keeps a logo's shape and transparency inside
/// the size; [blur] hides a spoiler on the box, as Emby can't blur images.
/// Emby serves images without a token. Refs read "itemId/Type/tag", or
/// "itemId/Chapter/index/tag".
ImageSource imageSource(Server server, ArtRef ref, int w, int h, {bool blur = false, bool logo = false}) {
  final parts = ref.path.split('/');
  final index = parts.length == 4 ? '/${parts[2]}' : '';
  return UrlImage(
    withQueryParams('${server.address}/Items/${parts[0]}/Images/${parts[1]}$index', {
      'Tag': parts.last,
      'MaxWidth': w,
      if (logo) 'MaxHeight': h,
      if (logo) 'Format': 'png',
      'Quality': 90,
    }).toString(),
    blur: blur,
  );
}
