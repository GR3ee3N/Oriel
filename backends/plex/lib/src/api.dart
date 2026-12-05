// Typed Plex endpoints. X-Plex-Container-Start/Size go in the query string,
// as client identity does.

import 'dart:convert';

import 'package:oriel_media/oriel_media.dart';

import 'client.dart';
import 'convert.dart';

final _cache = ReplyCache();

/// Clear browse replies after changes such as playback or watched-state updates.
void invalidate() => _cache.clear();

Params _paging(Page? page) => page == null ? {} : {'X-Plex-Container-Start': page.start, 'X-Plex-Container-Size': page.size};

// Key pages by start and size, so a size-0 count request never stands in
// for the first page.
String _pageKey(Page? page) => page == null ? 'all' : '${page.start}+${page.size}';

List<Json> _list(Object? v) => [for (final e in (v as List? ?? const [])) e as Json];

/// Movie and show libraries only.
Future<List<Json>> sections(Server server) async {
  final mc = await _cache.cached('${server.id}/sections', () => server.get('/library/sections'));
  return _list(mc['Directory']).where((d) => d['type'] == 'movie' || d['type'] == 'show').toList();
}

/// Home hubs such as Continue Watching and Recently Added.
Future<List<Json>> homeHubs(Server server) async {
  final mc = await _cache.cached('${server.id}/hubs', () => server.get('/hubs', {'count': 24, 'includeEmpty': 0, 'includeImages': 1}));
  return _list(mc['Hub']);
}

Future<Json> sectionItems(Server server, String section, {String? sort, bool unwatched = false, Map<String, String> filters = const {}, Page? page}) {
  final params = <String, Object?>{'sort': sort, 'unwatched': unwatched ? 1 : null, ...filters, ..._paging(page)};
  return _cache.cached('${server.id}/all/$section/${jsonEncode(params)}', () => server.get('/library/sections/$section/all', params));
}

/// Item metadata including versions, parts, streams, markers, chapters and images.
Future<Json?> metadata(Server server, String ratingKey) async {
  final mc = await _cache.cached('${server.id}/meta/$ratingKey', () => server.get('/library/metadata/$ratingKey', {'includeMarkers': 1, 'includeChapters': 1, 'includeOnDeck': 1, 'includeImages': 1, 'includeExtras': 1}));
  return _list(mc['Metadata']).firstOrNull;
}

/// Nonempty recommendation hubs for an item.
Future<List<Json>> related(Server server, String ratingKey) async {
  final mc = await _cache.cached('${server.id}/related/$ratingKey', () => server.get('/library/metadata/$ratingKey/related', {'count': 20}));
  return _list(mc['Hub']).where((h) => _list(h['Metadata']).isNotEmpty).toList();
}

String _decodeKey(Object? key) {
  final raw = '$key';
  try {
    return Uri.decodeComponent(raw);
  } on ArgumentError {
    return raw;
  }
}

/// Values for a library filter field such as 'genre' or 'decade', in the
/// server's order. Keys are decoded, e.g. 'de/12' rather than 'de%2F12'.
Future<List<Choice>> filterValues(Server server, String section, String field) async {
  final mc = await _cache.cached('${server.id}/values/$section/$field', () => server.get('/library/sections/$section/$field'));
  return [for (final d in _list(mc['Directory'])) Choice(_decodeKey(d['key']), d['title'] as String? ?? '')];
}

/// Recommendation hubs for one library, such as Recently Added and Top Unwatched.
Future<List<Json>> sectionHubs(Server server, String section) async {
  final mc = await _cache.cached('${server.id}/hubs/$section', () => server.get('/hubs/sections/$section', {'count': 20, 'includeImages': 1}));
  return _list(mc['Hub']).where((h) => _list(h['Metadata']).isNotEmpty).toList();
}

Future<Json> sectionCollections(Server server, String section, [Page? page]) =>
    _cache.cached('${server.id}/collections/$section/${_pageKey(page)}', () => server.get('/library/sections/$section/collections', _paging(page)));

/// The profile's video playlists.
Future<Json> playlists(Server server, [Page? page]) =>
    _cache.cached('${server.id}/playlists/${_pageKey(page)}', () => server.get('/playlists', {'playlistType': 'video', ..._paging(page)}));

Future<Json> playlistItems(Server server, String ratingKey, [Page? page]) =>
    _cache.cached('${server.id}/playlist/$ratingKey/${_pageKey(page)}', () => server.get('/playlists/$ratingKey/items', _paging(page)));

Future<Json> collectionItems(Server server, String ratingKey, [Page? page]) =>
    _cache.cached('${server.id}/collection/$ratingKey/${_pageKey(page)}', () => server.get('/library/collections/$ratingKey/children', _paging(page)));

/// Child items: seasons for a show, episodes for a season.
Future<List<Json>> children(Server server, String ratingKey) async {
  final mc = await _cache.cached('${server.id}/children/$ratingKey', () => server.get('/library/metadata/$ratingKey/children'));
  return _list(mc['Metadata']);
}

/// Counts by initial character for navigation through a title-sorted library.
Future<List<({String key, int size})>> firstCharacters(Server server, String section, bool unwatched, [Map<String, String> filters = const {}]) async {
  final mc = await _cache.cached('${server.id}/first/$section/$unwatched/${jsonEncode(filters)}', () => server.get('/library/sections/$section/firstCharacter', {'unwatched': unwatched ? 1 : null, ...filters}));
  // Use the literal title; Plex URL-encodes the key, e.g. '%23' for '#'.
  return [for (final d in _list(mc['Directory'])) (key: d['title'] as String? ?? '', size: (d['size'] as num?)?.toInt() ?? 0)];
}

/// Set watched state for a movie, episode, show or season and clear browse caches.
Future<void> setWatched(Server server, String ratingKey, bool watched) async {
  await server.call(watched ? '/:/scrobble' : '/:/unscrobble', {'key': ratingKey, 'identifier': 'com.plexapp.plugins.library'});
  invalidate();
}

Future<List<Json>> search(Server server, String query) async {
  final mc = await server.get('/hubs/search', {'query': query, 'limit': 20, 'includeCollections': 1});
  return _list(mc['Hub']).where((h) => ((h['size'] as num?) ?? 0) > 0 && ['movie', 'show', 'episode', 'collection'].contains(h['type'])).toList();
}

/// Rows from hubs.
List<Row> rows(List<Json> hubs) => hubs.map(row).toList();
