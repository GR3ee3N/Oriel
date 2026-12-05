// Spoiler protection: with the profile's setting on, unwatched episodes show
// their number, "[Spoilers removed]" for their title, summary and chapter
// names, and stills blurred by the server. Partial progress doesn't count as
// watched. Reveal on the show page lifts it for one episode until focus
// leaves it.

import 'package:flutter/foundation.dart';
import 'package:oriel_media/oriel_media.dart';

import 'format.dart';
import 'i18n.dart';
import 'prefs.dart';
import 'session.dart';

final revealed = ValueNotifier<String?>(null);

bool hidden(Item? item) {
  if (item == null || item.kind != Kind.episode || (item.plays ?? 0) > 0) return false;
  return prefs.hidesUnwatched(session.user?.id) && revealed.value != item.id;
}

/// Episode title as shown.
String episodeTitle(Item item) => hidden(item) ? t('episode.spoilers') : clean(item.title);

/// An episode's heading on its own screen: its title, or its number while hidden.
String episodeHeading(Item item) => hidden(item) ? t('episode.number', {'n': item.number ?? ''}).trim() : clean(item.title);

/// An episode's summary or chapter name as shown; absent text stays absent.
String? episodeText(Item? item, String? text) => text != null && text.isNotEmpty && hidden(item) ? t('episode.spoilers') : text;
