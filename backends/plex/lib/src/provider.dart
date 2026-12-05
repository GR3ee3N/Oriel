// Plex Media Server as a Provider, with the profile's plex.tv Watchlist.

import 'package:oriel_media/oriel_media.dart';

import 'api.dart' as api;
import 'client.dart';
import 'convert.dart' as convert;
import 'playback.dart';
import 'watchlist.dart';

const _sorts = {
  Sort.title: 'titleSort',
  Sort.added: 'addedAt:desc',
  Sort.released: 'originallyAvailableAt:desc',
  Sort.rating: 'audienceRating:desc',
  Sort.watched: 'lastViewedAt:desc',
  Sort.duration: 'duration:desc',
};

const _fields = {
  FilterField.genre: 'genre',
  FilterField.year: 'decade',
  FilterField.resolution: 'resolution',
  FilterField.hdr: 'hdr',
  FilterField.contentRating: 'contentRating',
};

Map<String, String> _filters(TitleQuery q) => {
      for (final e in q.filters.entries) _fields[e.key]!: e.key == FilterField.hdr ? '1' : e.value,
      if (q.person != null) 'actor': q.person!,
      if (q.collection != null) 'collection': q.collection!,
    };

class PlexProvider implements Provider {
  PlexProvider(this._server, String Function() profileToken)
      : playback = PlexPlayback(_server),
        watchlist = PlexWatchlist(_server, profileToken);

  final Server _server;

  @override
  final PlexPlayback playback;

  @override
  final PlexWatchlist watchlist;

  @override
  ServerInfo get server => ServerInfo(id: _server.id, name: _server.name, local: _server.local, address: _server.uri);

  @override
  MediaSource mediaSource() => MediaSource(_server.uri, {'X-Plex-Token': _server.token});

  @override
  Features get features => const Features(hdrFilter: true, savedTracks: true, collections: true);

  @override
  Future<List<Library>> libraries() async => [for (final d in await api.sections(_server)) ?convert.library(d)];

  @override
  void invalidate() => _server.cache.clear();

  @override
  Future<Paged<Item>> titles(String library, TitleQuery q, [PageRange? page]) async =>
      convert.paged(await api.sectionItems(_server, library, sort: _sorts[q.sort], unwatched: q.unwatched, filters: _filters(q), page: page));

  @override
  Future<List<Choice>> filterValues(String library, FilterField field) async {
    final values = await api.filterValues(_server, library, _fields[field]!);
    if (field != FilterField.contentRating) return values;
    // Plex lists ratings as "de/12"; the label reads "FSK 12".
    return [
      for (final v in values)
        Choice(v.key, switch (convert.ageRating(v.title)) { AgeRating(country: 'de', :final value) => 'FSK $value', AgeRating(:final value) => value, null => v.title }),
    ];
  }

  @override
  Future<List<({String key, int size})>> letters(String library, TitleQuery q) => api.firstCharacters(_server, library, q.unwatched, _filters(q));

  @override
  Future<List<MediaRow>> home() async => api.rows(await api.homeHubs(_server));

  @override
  Future<List<MediaRow>> libraryRows(String library) async => api.rows(await api.sectionHubs(_server, library));

  @override
  Future<Paged<Item>> collections(String library, [PageRange? page]) async =>
      convert.paged(await api.sectionCollections(_server, library, page));

  @override
  Future<Paged<Item>> collection(String id, [PageRange? page]) async => convert.paged(await api.collectionItems(_server, id, page));

  @override
  Future<Paged<Item>> playlists([PageRange? page]) async => convert.paged(await api.playlists(_server, page));

  @override
  Future<Paged<Item>> playlist(String id, [PageRange? page]) async => convert.paged(await api.playlistItems(_server, id, page));

  @override
  Future<Item?> item(String id) async {
    final m = await api.metadata(_server, id);
    return m == null ? null : convert.item(m);
  }

  @override
  Future<List<Item>> children(String id) async => (await api.children(_server, id)).map(convert.item).toList();

  @override
  Future<List<MediaRow>> related(String id) async => api.rows(await api.related(_server, id));

  @override
  Future<List<MediaRow>> search(String text) async => api.rows(await api.search(_server, text));

  @override
  Future<void> setWatched(String id, bool watched) => api.setWatched(_server, id, watched);

  @override
  ImageSource image(ArtRef ref, int w, int h, {bool blur = false, bool logo = false}) =>
      logo ? logoSource(_server, ref, w, h) : imageSource(_server, ref, w, h, blur: blur);
}
