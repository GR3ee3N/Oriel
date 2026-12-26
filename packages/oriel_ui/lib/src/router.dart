// The screen stack on the current tab. Screens below the top stay mounted, so
// Back returns to their focus and scroll position. Each entry gets its own
// focus scope.

import 'package:flutter/foundation.dart';
import 'package:oriel_media/oriel_media.dart';

sealed class AppRoute {
  const AppRoute();
}

class HomeRoute extends AppRoute {
  const HomeRoute();
}

class LibraryRoute extends AppRoute {
  const LibraryRoute(this.section, this.title, [this.type]);
  final String section, title;
  final LibraryKind? type;
  @override
  bool operator ==(Object other) => other is LibraryRoute && other.section == section;
  @override
  int get hashCode => Object.hash(runtimeType, section);
}

class SearchRoute extends AppRoute {
  const SearchRoute();
}

class WatchlistRoute extends AppRoute {
  const WatchlistRoute();
}

class PlaylistsRoute extends AppRoute {
  const PlaylistsRoute();
}

class SettingsRoute extends AppRoute {
  const SettingsRoute();
}

class MovieRoute extends AppRoute {
  const MovieRoute(this.id);
  final String id;
}

class ShowRoute extends AppRoute {
  const ShowRoute(this.id);
  final String id;
}

/// A show's season with its episodes, open on [episode] or the season's next one.
class SeasonRoute extends AppRoute {
  const SeasonRoute(this.show, this.season, [this.episode]);
  final String show, season;
  final String? episode;
}

class CollectionRoute extends AppRoute {
  const CollectionRoute(this.id, this.title);
  final String id, title;
}

class PlaylistRoute extends AppRoute {
  const PlaylistRoute(this.id, this.title);
  final String id, title;
}

/// A library's titles featuring one person or in one collection; the whole
/// server's when [section] is empty.
class TitlesRoute extends AppRoute {
  const TitlesRoute(this.section, this.title, {this.person, this.collection});
  final String section, title;
  final String? person, collection;
}

class RemoteRoute extends AppRoute {
  const RemoteRoute(this.guid, this.title);
  final String guid, title;
}

class Entry {
  Entry(this.route) : scope = 'screen-${_next++}';
  static int _next = 0;
  final AppRoute route;
  final String scope;
}

final stack = ValueNotifier<List<Entry>>([Entry(const HomeRoute())]);

Entry top() => stack.value.last;
Entry root() => stack.value.first;

void push(AppRoute route) => stack.value = [...stack.value, Entry(route)];

/// Remove the top screen; false at the tab's root.
bool pop() {
  if (stack.value.length <= 1) return false;
  stack.value = stack.value.sublist(0, stack.value.length - 1);
  return true;
}

/// Switch to a tab, starting a new stack unless it's already showing.
void tab(AppRoute route) {
  if (stack.value.length == 1 && root().route == route) return;
  stack.value = [Entry(route)];
}

/// Return to Home. A Home already under the detail stack stays mounted, so
/// it keeps its focus and scroll position.
void goHome() {
  if (root().route is! HomeRoute) return tab(const HomeRoute());
  if (stack.value.length > 1) stack.value = [stack.value.first];
}
