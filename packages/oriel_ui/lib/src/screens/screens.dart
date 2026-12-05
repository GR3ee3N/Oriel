// The screen stack. Stacked screens stay mounted
// in focus scopes of their own so Back restores their state; only the top
// one shows.

import 'package:flutter/widgets.dart';
import 'package:oriel_media/oriel_media.dart';

import '../nav.dart';
import '../router.dart';
import '../session.dart';
import 'home.dart';
import 'library.dart';
import 'lists.dart';
import 'movie.dart';
import 'search.dart';
import 'season.dart';
import 'settings.dart';
import 'show.dart';

class Screens extends StatefulWidget {
  const Screens({super.key});

  @override
  State<Screens> createState() => _ScreensState();
}

class _ScreensState extends State<Screens> {
  final _built = <Entry, Widget>{};

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: stack,
        builder: (context, entries, _) {
          _built.removeWhere((e, _) => !entries.contains(e));
          return Stack(children: [
            for (final e in entries)
              Positioned.fill(
                key: ObjectKey(e),
                child: Offstage(
                  offstage: e != entries.last,
                  child: TickerMode(
                    enabled: e == entries.last,
                    child: Scope(name: e.scope, child: _built.putIfAbsent(e, () => screenFor(e.route))),
                  ),
                ),
              ),
          ]);
        },
      );
}

Widget screenFor(AppRoute r) => switch (r) {
      HomeRoute() => const Home(),
      MovieRoute(:final id) => Movie(id: id),
      LibraryRoute(:final section, :final title, :final type) => LibraryPage(section: section, title: title, type: type),
      SearchRoute() => const Search(),
      SettingsRoute() => const Settings(),
      WatchlistRoute() => const WatchlistPage(),
      PlaylistsRoute() => const Playlists(),
      RemoteRoute(:final guid, :final title) => Remote(guid: guid, title: title),
      PlaylistRoute(:final id, :final title) =>
        Titles(title: title, listKey: id, load: (start, size) => session.provider.playlist(id, PageRange(start, size)), queue: (shuffle) => PlaylistSource(id, shuffle: shuffle)),
      CollectionRoute(:final id, :final title) =>
        Titles(title: title, listKey: id, load: (start, size) => session.provider.collection(id, PageRange(start, size)), queue: (shuffle) => CollectionSource(id, shuffle: shuffle)),
      TitlesRoute(:final section, :final title, :final person, :final collection) => Titles(
          title: title,
          listKey: '$section/$person/$collection',
          load: (start, size) => session.provider.titles(section, TitleQuery(sort: Sort.released, person: person, collection: collection), PageRange(start, size)),
        ),
      ShowRoute(:final id) => ShowPage(id: id),
      SeasonRoute(:final show, :final season, :final episode) => Season(show: show, season: season, episode: episode),
    };
