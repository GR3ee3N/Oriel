// Settings screen preferences, kept in the add-on's store.

import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'theme.dart';

/// Colours for the accent, chosen for contrast with the accent text colour.
/// The first entry is the default.
const accents = [
  (id: 'periwinkle', label: 'Periwinkle', color: Color(0xff8c9eff)),
  (id: 'sky', label: 'Sky', color: Color(0xff6ec6ff)),
  (id: 'teal', label: 'Teal', color: Color(0xff4fd1c5)),
  (id: 'green', label: 'Green', color: Color(0xff8bd17c)),
  (id: 'amber', label: 'Amber', color: Color(0xfff5b841)),
  (id: 'coral', label: 'Coral', color: Color(0xffff8a73)),
  (id: 'pink', label: 'Pink', color: Color(0xffff8fc6)),
  (id: 'violet', label: 'Violet', color: Color(0xffb69cff)),
];

({String id, String label, Color color}) accentOf(String id) => accents.firstWhere((a) => a.id == id, orElse: () => accents.first);

/// What playback shows in the final credits: nothing, Up next, or Up next
/// counting down to the next entry.
enum CreditsMode { off, manual, auto }

class Prefs {
  /// Local and remote bitrate limits in kbps; 0 requests the original file.
  int qualityLocal = 0;
  int qualityRemote = 0;

  /// Reuse the last profile at startup without asking for its PIN.
  bool autoSignIn = false;

  /// Skip intros after the countdown unless dismissed.
  bool autoSkipIntro = false;

  CreditsMode skipCredits = CreditsMode.auto;
  String accent = accents.first.id;

  /// Drop zoom and slides from focus movement.
  bool reduceMotion = false;

  /// Log navigation and key delivery times.
  bool debugLog = false;

  Map<String, Object?> toJson() => {
        'qualityLocal': qualityLocal,
        'qualityRemote': qualityRemote,
        'autoSignIn': autoSignIn,
        'autoSkipIntro': autoSkipIntro,
        'skipCredits': skipCredits.name,
        'accent': accent,
        'reduceMotion': reduceMotion,
        'debugLog': debugLog,
      };
}

final prefs = Prefs();

/// Changes when a preference does, for screens that show them.
final prefsVersion = ValueNotifier(0);

enum LibraryView { recommended, library, collections }

class LibraryState {
  const LibraryState({this.view = LibraryView.library, this.query = const TitleQuery()});
  final LibraryView view;
  final TitleQuery query;

  Map<String, Object?> toJson() => {
        'view': view.name,
        'sort': query.sort.name,
        'unwatched': query.unwatched,
        'filters': {for (final e in query.filters.entries) e.key.name: e.value},
      };

  static LibraryState fromJson(Map<String, Object?> j) {
    final sort = Sort.values.where((s) => s.name == j['sort']).firstOrNull ?? Sort.title;
    final filters = <FilterField, String>{};
    for (final e in ((j['filters'] as Map?) ?? const {}).entries) {
      final field = FilterField.values.where((f) => f.name == e.key).firstOrNull;
      if (field != null) filters[field] = '${e.value}';
    }
    return LibraryState(
      view: LibraryView.values.where((v) => v.name == j['view']).firstOrNull ?? LibraryView.library,
      query: TitleQuery(sort: sort, unwatched: j['unwatched'] == true, filters: filters),
    );
  }
}

Map<String, LibraryState> _libraries = {};
Map<String, bool> _spoilers = {};

/// Changes with the spoiler setting, for screens that hide episode details.
final spoilerVersion = ValueNotifier(0);

void loadPrefs(Map<String, Object?> saved) {
  prefs
    ..qualityLocal = (saved['qualityLocal'] as num?)?.toInt() ?? 0
    ..qualityRemote = (saved['qualityRemote'] as num?)?.toInt() ?? 0
    ..autoSignIn = saved['autoSignIn'] == true
    ..autoSkipIntro = saved['autoSkipIntro'] == true
    ..skipCredits = CreditsMode.values.asNameMap()[saved['skipCredits']] ?? CreditsMode.auto
    ..accent = saved['accent'] as String? ?? accents.first.id
    ..reduceMotion = saved['reduceMotion'] == true
    ..debugLog = saved['debugLog'] == true;
  debugLogging = prefs.debugLog;
  accent.value = accentOf(prefs.accent).color;
  reduceMotion.value = prefs.reduceMotion;
  _libraries = {for (final e in ((saved['libraries'] as Map?) ?? const {}).entries) e.key as String: LibraryState.fromJson((e.value as Map).cast())};
  _spoilers = ((saved['hideUnwatched'] as Map?) ?? const {}).cast<String, bool>();
}

/// Saved view, sort and filters for a library; [key] is profile/server/section.
LibraryState libraryState(String key) => _libraries[key] ?? const LibraryState();

void saveLibraryState(String key, LibraryState state) {
  _libraries = {..._libraries, key: state};
  store.save({'libraries': {for (final e in _libraries.entries) e.key: e.value.toJson()}}).catchError((Object e) => log('prefs: $e'));
}

/// Hide unwatched episode titles and summaries and blur their stills for this profile.
bool hidesUnwatched(String? profile) => profile != null && _spoilers[profile] == true;

void setHidesUnwatched(String profile, bool on) {
  _spoilers = {..._spoilers, profile: on};
  spoilerVersion.value++;
  store.save({'hideUnwatched': _spoilers}).catchError((Object e) => log('prefs: $e'));
}

void setPref(String key, Object value) {
  switch (key) {
    case 'qualityLocal':
      prefs.qualityLocal = value as int;
    case 'qualityRemote':
      prefs.qualityRemote = value as int;
    case 'autoSignIn':
      prefs.autoSignIn = value as bool;
    case 'autoSkipIntro':
      prefs.autoSkipIntro = value as bool;
    case 'skipCredits':
      prefs.skipCredits = CreditsMode.values.byName(value as String);
    case 'accent':
      prefs.accent = value as String;
      accent.value = accentOf(value).color;
    case 'reduceMotion':
      prefs.reduceMotion = value as bool;
      reduceMotion.value = value;
    case 'debugLog':
      prefs.debugLog = debugLogging = value as bool;
      bridge.send('debug-log', {'on': value});
  }
  prefsVersion.value++;
  store.save({key: value}).catchError((Object e) => log('prefs: $e'));
}
