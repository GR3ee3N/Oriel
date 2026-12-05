// Catalog reads that browsing and play queues share: details, a show's
// seasons and episodes, and titles from a catalog query.

import 'package:oriel_media/oriel_media.dart';

import 'api.dart' as api;
import 'client.dart';
import 'convert.dart';

/// A catalog query answers at most this many titles at once.
const _limit = 100;

/// An item's full details.
Future<Json> detail(Server server, String id) async => ((await api.get(server, '/catalog/items/$id', api.widths)) as Map).cast();

/// A show's seasons as Silo lists them and as items carrying the show's
/// artwork, with the show itself.
Future<({Item parent, List<Json> list, List<Item> items})> seasons(Server server, String show) async {
  final parent = item(await detail(server, show));
  final r = (await api.get(server, '/catalog/series/$show/seasons', api.widths)) as Map;
  final list = jsonList(r['items']);
  final art = parent.art.copyWith(showImage: parent.art.image, showBackdrop: parent.art.backdrop);
  return (parent: parent, list: list, items: [for (final s in list) season(s, Ref(show, title: parent.title), art)]);
}

/// The episodes of a season item.
Future<List<Item>> episodes(Server server, String show, Item parent) async {
  final r = (await api.get(server, '/catalog/series/$show/seasons/${parent.number}/episodes', api.widths)) as Map;
  return [for (final e in jsonList(r['items'])) episode(e, parent)];
}

/// [size] titles from [start] of a catalog query, in pages the server allows.
Future<Paged<Item>> browse(Server server, Json request, int start, int size, [String? library]) async {
  final first = (await api.query(server, '/catalog/query', {...request, 'limit': size.clamp(1, _limit), if (start > 0) 'seek': start}, api.widths)) as Map;
  final found = jsonList(first['items']);
  String? next(Map r) => (r['page'] as Map?)?['has_more'] == true ? (r['page'] as Map)['next_cursor'] as String? : null;
  final seen = <String>{};
  var cursor = next(first);
  while (cursor != null && cursor.isNotEmpty && seen.add(cursor) && found.length < size) {
    final r = (await api.query(server, '/catalog/query', {...request, 'limit': (size - found.length).clamp(1, _limit), 'cursor': cursor}, api.widths)) as Map;
    final batch = jsonList(r['items']);
    if (batch.isEmpty) break;
    found.addAll(batch);
    cursor = next(r);
  }
  return Paged((first['total'] as num?)?.toInt() ?? found.length, size == 0 ? [] : [for (final i in found.take(size)) item(i, library)]);
}

/// The titles of a library collection, in its order.
Json collectionRequest(String id) => {'source': 'library_collection', 'collection_id': id, 'type': 'video'};
