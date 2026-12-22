// Shared item actions for Select and Play on every screen.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'format.dart';
import 'player/playback.dart';
import 'router.dart';
import 'session.dart';

void open(Item item) {
  switch (item.kind) {
    case Kind.movie:
      return push(MovieRoute(item.id));
    case Kind.show:
      return push(ShowRoute(item.id));
    // Seasons & episodes open on their season; Back returns to where they were.
    case Kind.season:
      final show = item.show;
      if (show == null) return log('open: season ${item.id} has no show');
      return push(SeasonRoute(show.id, item.id));
    case Kind.episode:
      final show = item.show;
      if (show == null) return log('open: episode ${item.id} has no show');
      if (item.season == null) return push(ShowRoute(show.id));
      return push(SeasonRoute(show.id, item.season!.id, item.id));
    case Kind.collection:
      return push(CollectionRoute(item.id, clean(item.title)));
    case Kind.playlist:
      return push(PlaylistRoute(item.id, clean(item.title)));
    default:
      log('open: no page for a ${item.kind.name}');
  }
}

/// The season a show page opens on: its next episode's, else the first
/// season that isn't Specials. Specials only when nothing else is there.
String? firstSeason(List<Item>? seasons, [Item? next]) {
  if (seasons == null || seasons.isEmpty) return null;
  final id = next?.season?.id;
  return (seasons.where((s) => s.id == id && s.number != 0).firstOrNull ?? seasons.where((s) => s.number != 0).firstOrNull ?? seasons.first).id;
}

/// The episode a season opens on: part-watched, else the first unwatched,
/// else the first.
Item? nextEpisode(List<Item>? episodes) {
  if (episodes == null || episodes.isEmpty) return null;
  return episodes.where((e) => (e.position ?? 0) > 0).firstOrNull ?? episodes.where((e) => (e.plays ?? 0) == 0).firstOrNull ?? episodes.first;
}

Timer? _prefetchTimer;

Future<T?> _quiet<T>(Future<T> f) => f.then<T?>((v) => v).catchError((Object _) => null);

/// Once focus settles on [item], fetch what its page loads first, so
/// opening it shows the page from the cache. Entries last one minute.
void prefetch(Item item) {
  _prefetchTimer?.cancel();
  _prefetchTimer = Timer(const Duration(milliseconds: 300), () {
    if (!session.hasProvider) return;
    final server = session.provider;
    if (item.kind == Kind.movie) {
      _quiet(server.item(item.id));
      return;
    }
    final show = item.kind == Kind.show ? item.id : (item.kind == Kind.season || item.kind == Kind.episode ? item.show?.id : null);
    if (show == null) return;
    final details = _quiet(server.item(show));
    final seasons = _quiet(server.children(show));
    final season = item.kind == Kind.season ? item.id : (item.kind == Kind.episode ? item.season?.id : null);
    if (season != null) {
      _quiet(server.children(season));
      return;
    }
    details.then((s) async {
      final next = s?.next;
      final key = next != null ? next.season?.id : firstSeason(await seasons);
      if (key != null) await _quiet(server.children(key));
    });
  });
}

/// List titles featuring [person] in the item's library, or on the whole
/// server when the item doesn't name its library.
void openPerson(Item item, Person person) {
  if (person.id == null) return;
  push(TitlesRoute(item.library ?? '', person.name, person: person.id));
}

// Version chosen per title on its detail page, for this run of Oriel. Item
// ids are local to a server, so each choice is scoped to the current one.
final versions = ValueNotifier<Map<String, int>>({});
String _versionKey(String id) => '${session.provider.server.id}|$id';

/// Index in item.versions of the version Play starts.
int chosenVersion(String id) => versions.value[_versionKey(id)] ?? 0;

Item chosenProgress(Item item) =>
    session.hasProvider && (item.versions?.length ?? 0) > 1 ? item.withVersionProgress(chosenVersion(item.id)) : item;

void chooseVersion(String id, int index) => versions.value = {...versions.value, _versionKey(id): index};

/// Start playback, showing "Starting…" on the button until Kodi has the
/// file and ignoring repeated presses.
class Starter extends ValueNotifier<bool> {
  Starter() : super(false);
  bool _disposed = false;

  void start(Item item, [bool fromStart = false]) {
    if (_disposed || value) return;
    value = true;
    play(item, fromStart).catchError((Object e) => log('play: $e')).whenComplete(() {
      if (!_disposed) value = false;
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Resume movies and episodes unless [fromStart] is set; an episode plays
/// on through the rest of its show. For shows, play the next episode; for
/// seasons, play the first unwatched episode or the first.
Future<void> play(Item item, [bool fromStart = false]) {
  if (!session.hasProvider) return Future.value();
  return _play(session.provider, item, fromStart);
}

Future<void> _play(Provider server, Item item, bool fromStart) async {
  if (item.kind == Kind.show) {
    final show = await server.item(item.id);
    final next = show?.next ?? (show != null ? await _firstEpisode(server, show.id) : null);
    if (next != null) return _play(server, next, fromStart);
    return;
  }
  if (item.kind == Kind.season) {
    final next = nextEpisode(await server.children(item.id));
    if (next != null) return _play(server, next, fromStart);
    return;
  }
  // Clips are extras such as trailers.
  if (item.kind != Kind.movie && item.kind != Kind.episode && item.kind != Kind.clip) return;
  if (!session.hasProvider || !identical(session.provider, server)) return;
  await player.start(item, fromStart, chosenVersion(item.id));
}

/// Play a whole collection or playlist in its order, or shuffled by the
/// server, starting with the first entry from its start.
Future<void> playAll(QueueSource source) => player.startQueue(source, true);

Future<Item?> _firstEpisode(Provider server, String show) async {
  final first = firstSeason(await server.children(show));
  return first != null ? (await server.children(first)).firstOrNull : null;
}
