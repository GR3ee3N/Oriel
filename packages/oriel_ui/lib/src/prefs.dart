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

/// How playback handles skippable credits segments: off, button, or automatic.
enum CreditsMode { off, manual, auto }

/// When the Post-Play / Up next screen opens.
enum UpNextWhen { whenFinished, finalCredits }

const finalCreditsCountdown = 5;

/// Allowed Auto play countdown lengths in seconds; 0 starts immediately.
const autoPlayCountdowns = [0, finalCreditsCountdown, 10, 15, 30];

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

class Prefs with ChangeNotifier {
  Prefs({Store? settings}) : _settings = settings;

  final Store? _settings;
  Store get _store => _settings ?? store;

  /// Local and remote bitrate limits in kbps; 0 requests the original file.
  int _qualityLocal = 0;
  int _qualityRemote = 0;

  /// Reuse the last profile at startup without asking for its PIN.
  bool _autoSignIn = false;

  /// Skip intros after the countdown unless dismissed.
  bool _autoSkipIntro = false;

  CreditsMode _skipCredits = CreditsMode.manual;
  UpNextWhen _upNextWhen = UpNextWhen.whenFinished;
  bool _autoPlay = true;
  int _autoPlayCountdown = 10;

  String _accent = accents.first.id;

  /// Drop zoom and slides from focus movement.
  bool _reduceMotion = false;

  /// Log extra network, discovery and playback details.
  bool _debugLog = false;

  Map<String, LibraryState> _libraries = {};
  Map<String, bool> _spoilers = {};

  /// Changes with the spoiler setting, for screens that hide episode details.
  final spoilerVersion = ValueNotifier(0);

  int get qualityLocal => _qualityLocal;
  int get qualityRemote => _qualityRemote;
  bool get autoSignIn => _autoSignIn;
  bool get autoSkipIntro => _autoSkipIntro;
  CreditsMode get skipCredits => _skipCredits;
  UpNextWhen get upNextWhen => _upNextWhen;
  bool get autoPlay => _autoPlay;
  int get autoPlayCountdown => _autoPlayCountdown;
  String get accent => _accent;
  bool get reduceMotion => _reduceMotion;
  bool get debugLog => _debugLog;

  AppThemeData get theme => AppThemeData(accent: accentOf(_accent).color, reduceMotion: _reduceMotion);

  void setQualityLocal(int kbps) {
    if (_qualityLocal == kbps) return;
    _qualityLocal = kbps;
    _save('qualityLocal', kbps);
  }

  void setQualityRemote(int kbps) {
    if (_qualityRemote == kbps) return;
    _qualityRemote = kbps;
    _save('qualityRemote', kbps);
  }

  void setAutoSignIn(bool on) {
    if (_autoSignIn == on) return;
    _autoSignIn = on;
    _save('autoSignIn', on);
  }

  void setAutoSkipIntro(bool on) {
    if (_autoSkipIntro == on) return;
    _autoSkipIntro = on;
    _save('autoSkipIntro', on);
  }

  void setSkipCredits(CreditsMode mode) {
    if (_skipCredits == mode) return;
    _skipCredits = mode;
    _save('skipCredits', mode.name);
  }

  void setUpNextWhen(UpNextWhen when) {
    if (_upNextWhen == when) return;
    _upNextWhen = when;
    if (when == UpNextWhen.finalCredits && _autoPlayCountdown == 0) {
      _autoPlayCountdown = finalCreditsCountdown;
      _saveAll({'upNextWhen': when.name, 'autoPlayCountdown': _autoPlayCountdown});
      return;
    }
    _save('upNextWhen', when.name);
  }

  void setAutoPlay(bool on) {
    if (_autoPlay == on) return;
    _autoPlay = on;
    _save('autoPlay', on);
  }

  void setAutoPlayCountdown(int seconds) {
    final normalized = autoPlayCountdowns.contains(seconds) ? seconds : 10;
    if (_autoPlayCountdown == normalized) return;
    _autoPlayCountdown = normalized;
    if (normalized == 0 && _upNextWhen == UpNextWhen.finalCredits) {
      _upNextWhen = UpNextWhen.whenFinished;
      _saveAll({'autoPlayCountdown': normalized, 'upNextWhen': _upNextWhen.name});
      return;
    }
    _save('autoPlayCountdown', normalized);
  }

  void setAccent(String id) {
    if (_accent == id) return;
    _accent = id;
    _save('accent', id);
  }

  void setReduceMotion(bool on) {
    if (_reduceMotion == on) return;
    _reduceMotion = on;
    _save('reduceMotion', on);
  }

  void setDebugLog(bool on) {
    if (_debugLog == on) return;
    _debugLog = debugLogging = on;
    bridge.send('debug-log', {'on': on});
    _save('debugLog', on);
  }

  void _save(String key, Object value) => _saveAll({key: value});

  void _saveAll(Map<String, Object> values) {
    notifyListeners();
    _store.save(values).catchError((Object e) => log('prefs: $e'));
  }

  void load(Map<String, Object?> saved) {
    _qualityLocal = (saved['qualityLocal'] as num?)?.toInt() ?? 0;
    _qualityRemote = (saved['qualityRemote'] as num?)?.toInt() ?? 0;
    _autoSignIn = saved['autoSignIn'] == true;
    _autoSkipIntro = saved['autoSkipIntro'] == true;
    _skipCredits = CreditsMode.values.asNameMap()[saved['skipCredits']] ?? CreditsMode.manual;
    _upNextWhen = UpNextWhen.values.asNameMap()[saved['upNextWhen']] ?? UpNextWhen.whenFinished;
    _autoPlay = saved['autoPlay'] is bool ? saved['autoPlay']! as bool : true;
    final countdown = (saved['autoPlayCountdown'] as num?)?.toInt();
    _autoPlayCountdown = countdown != null && autoPlayCountdowns.contains(countdown) ? countdown : 10;
    if (_autoPlayCountdown == 0 && _upNextWhen == UpNextWhen.finalCredits) {
      _upNextWhen = UpNextWhen.whenFinished;
    }
    _accent = saved['accent'] as String? ?? accents.first.id;
    _reduceMotion = saved['reduceMotion'] == true;
    _debugLog = saved['debugLog'] == true;
    debugLogging = _debugLog;
    _libraries = {
      if (saved['libraries'] case final Map libs)
        for (final e in libs.entries)
          if (e.key is String && e.value is Map)
            e.key as String: LibraryState.fromJson({
              for (final kv in (e.value as Map).entries)
                if (kv.key is String) kv.key as String: kv.value,
            }),
    };
    _spoilers = {
      if (saved['hideUnwatched'] case final Map sp)
        for (final e in sp.entries)
          if (e.key is String && e.value is bool) e.key as String: e.value as bool,
    };
    spoilerVersion.value++;
    notifyListeners();
  }

  /// Saved view, sort and filters for a library; [key] is profile/server/section.
  LibraryState libraryState(String key) => _libraries[key] ?? const LibraryState();

  void saveLibraryState(String key, LibraryState state) {
    _libraries = {..._libraries, key: state};
    _store.save({'libraries': {for (final e in _libraries.entries) e.key: e.value.toJson()}}).catchError((Object e) => log('prefs: $e'));
  }

  /// Hide unwatched episode titles and summaries and blur their stills for this profile.
  bool hidesUnwatched(String? profile) => profile != null && _spoilers[profile] == true;

  void setHidesUnwatched(String profile, bool on) {
    if ((_spoilers[profile] ?? false) == on) return;
    _spoilers = {..._spoilers, profile: on};
    spoilerVersion.value++;
    _store.save({'hideUnwatched': _spoilers}).catchError((Object e) => log('prefs: $e'));
  }

  @override
  void dispose() {
    spoilerVersion.dispose();
    super.dispose();
  }
}

final prefs = Prefs();
