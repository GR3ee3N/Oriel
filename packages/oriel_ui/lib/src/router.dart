// The screen stack on the current tab. Screens below the top stay mounted, so
// Back returns to their focus and scroll position. Each entry gets its own
// focus scope.

import 'package:flutter/foundation.dart';

sealed class Route {
  const Route();
  String get key;
}

class HomeRoute extends Route {
  const HomeRoute();
  @override
  String get key => 'home';
}

class LibraryRoute extends Route {
  const LibraryRoute(this.section, this.title, [this.type]);
  final String section, title;
  final String? type;
  @override
  String get key => 'library/$section';
}

class SearchRoute extends Route {
  const SearchRoute();
  @override
  String get key => 'search';
}

class WatchlistRoute extends Route {
  const WatchlistRoute();
  @override
  String get key => 'watchlist';
}

class PlaylistsRoute extends Route {
  const PlaylistsRoute();
  @override
  String get key => 'playlists';
}

class SettingsRoute extends Route {
  const SettingsRoute();
  @override
  String get key => 'settings';
}

class MovieRoute extends Route {
  const MovieRoute(this.id);
  final String id;
  @override
  String get key => 'movie/$id';
}

class ShowRoute extends Route {
  const ShowRoute(this.id);
  final String id;
  @override
  String get key => 'show/$id';
}

/// A show's season with its episodes, open on [episode] or the season's next one.
class SeasonRoute extends Route {
  const SeasonRoute(this.show, this.season, [this.episode]);
  final String show, season;
  final String? episode;
  @override
  String get key => 'season/$show/$season/$episode';
}

class CollectionRoute extends Route {
  const CollectionRoute(this.id, this.title);
  final String id, title;
  @override
  String get key => 'collection/$id';
}

class PlaylistRoute extends Route {
  const PlaylistRoute(this.id, this.title);
  final String id, title;
  @override
  String get key => 'playlist/$id';
}

/// A library's titles featuring one person or in one collection; the whole
/// server's when [section] is empty.
class TitlesRoute extends Route {
  const TitlesRoute(this.section, this.title, {this.person, this.collection});
  final String section, title;
  final String? person, collection;
  @override
  String get key => 'titles/$section/$person/$collection';
}

class RemoteRoute extends Route {
  const RemoteRoute(this.guid, this.title);
  final String guid, title;
  @override
  String get key => 'remote/$guid';
}

class Entry {
  Entry(this.route) : scope = 'screen-${_next++}';
  static int _next = 0;
  final Route route;
  final String scope;
}

final stack = ValueNotifier<List<Entry>>([Entry(const HomeRoute())]);

Entry top() => stack.value.last;
Entry root() => stack.value.first;

void push(Route route) => stack.value = [...stack.value, Entry(route)];

/// Remove the top screen; false at the tab's root.
bool pop() {
  if (stack.value.length <= 1) return false;
  stack.value = stack.value.sublist(0, stack.value.length - 1);
  return true;
}

/// Switch to a tab, starting a new stack unless it's already showing.
void tab(Route route) {
  if (stack.value.length == 1 && root().route.key == route.key) return;
  stack.value = [Entry(route)];
}

/// Return to Home. A Home already under the detail stack stays mounted, so
/// it keeps its focus and scroll position.
void goHome() {
  if (root().route is! HomeRoute) return tab(const HomeRoute());
  if (stack.value.length > 1) stack.value = [stack.value.first];
}
