// The optional extra fonts: colour emoji and scripts Inter lacks. The
// add-on downloads them (addon/fonts.py) into its data folder. faces.json
// there lists each face with its font files, one per weight, and the
// characters it adds; a face loads the first time a text widget needs one of
// them. Text that uses those scripts picks up the loaded faces. The app
// offers the download once when a widget needs one of those scripts.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:oriel_kodi/oriel_kodi.dart';

import 'data.dart';

/// The loaded slices' families, in the order text tries them.
List<String> extraFonts = const [];

/// Notifies text widgets when the list of fallback families changes.
final fontsVersion = ValueNotifier(0);

class _Face {
  _Face(this.name, this.files, this.ranges);
  final String name;
  final List<String> files;

  /// Start and end code points, in pairs, ascending.
  final List<int> ranges;
  bool loading = false;
  bool loaded = false;

  bool covers(int c) {
    var lo = 0, hi = ranges.length ~/ 2 - 1;
    while (lo <= hi) {
      final mid = (lo + hi) ~/ 2;
      if (c < ranges[2 * mid]) {
        hi = mid - 1;
      } else if (c > ranges[2 * mid + 1]) {
        lo = mid + 1;
      } else {
        return true;
      }
    }
    return false;
  }
}

String? _version;
List<_Face> _faces = const [];

// Code points past Latin used by text widgets before or after installation.
final _seen = <int>{};
const _seenMax = 50000;

final _textSeen = ValueNotifier(false);
final _asked = ValueNotifier(true);

/// Changes with what [fontsOffered] reads.
final Listenable fontsOfferChanged = Listenable.merge([_textSeen, _asked, appSteady]);

List<String> _scripts = const [];
RegExp? _missingScript;
final _pending = <int>[];
bool _flushScheduled = false;

/// Code points Inter covers (Latin, Greek, Cyrillic, general punctuation,
/// arrows, and common UI symbols) that never need an optional font slice.
bool _inInter(int c) {
  if (c < 0x500) return true;
  if (c >= 0x1E00 && c <= 0x20CF) return true;
  if (c >= 0x2150 && c <= 0x2199) return true;
  return c == 0x2122 || c == 0x2212 || c == 0x2605 || c == 0x2606 || c == 0x2713 || c == 0x2717;
}

_Face? _faceFor(int c) {
  for (final f in _faces) {
    if (f.covers(c)) return f;
  }
  return null;
}

void _checkOffer(Iterable<int> chars) {
  if (_textSeen.value || _missingScript == null || chars.isEmpty) return;
  if (_missingScript!.hasMatch(String.fromCharCodes(chars))) {
    _textSeen.value = true;
  }
}

void _scheduleFlush() {
  if (_flushScheduled) return;
  _flushScheduled = true;
  scheduleMicrotask(() {
    _flushScheduled = false;
    if (_pending.isEmpty) return;
    final batch = List<int>.of(_pending);
    _pending.clear();
    _checkOffer(batch);
    _need(batch);
  });
}

/// Request the slices for this text and report whether it can use an extra font.
bool needTextFonts(String text) {
  var nonLatin = false;
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) >= 0x500) {
      nonLatin = true;
      break;
    }
  }
  if (!nonLatin) return false;
  var usesFallback = false;
  var added = false;
  for (final c in text.runes) {
    if (_inInter(c)) continue;
    if (_faces.isNotEmpty && _faceFor(c) == null) continue;
    usesFallback = true;
    if (_seen.length < _seenMax && _seen.add(c)) {
      _pending.add(c);
      added = true;
    }
  }
  if (added) _scheduleFlush();
  return usesFallback;
}

void loadFontsAsked(Map<String, Object?> saved) => _asked.value = saved['fontsAsked'] == true;

/// Offer missing fonts once a text widget needs them.
bool get fontsOffered => _textSeen.value && !_asked.value && appState.value.fonts?.status == FontsStatus.missing;

void answerFonts(bool download) {
  _asked.value = true;
  store.save({'fontsAsked': true}).catchError((Object e) => log('fonts: $e'));
  if (download) bridge.send('fonts-install');
}

int fontsSize() => ((appState.value.fonts?.size ?? 0) / 1e6).round();

/// Override for tests to point font loading at a temporary folder.
String? fontsDirOverride;

File _file(String name) => File('${fontsDirOverride ?? '$dataDir/fonts'}/$name');

bool _validScript(String s) {
  try {
    RegExp('\\p{Script=$s}', unicode: true);
    return true;
  } on FormatException {
    return false;
  }
}

RegExp? _buildScriptPattern(List<String> scripts) {
  if (scripts.isEmpty) return null;
  try {
    return RegExp('[${scripts.map((s) => '\\p{Script=$s}').join()}]', unicode: true);
  } on FormatException catch (e) {
    log('fonts: $e');
    final valid = [
      for (final s in scripts)
        if (_validScript(s)) '\\p{Script=$s}',
    ];
    return valid.isEmpty ? null : RegExp('[${valid.join()}]', unicode: true);
  }
}

List<_Face> _parse(String json) => [
      for (final f in ((jsonDecode(json) as Map)['faces'] as List).cast<Map>())
        _Face(f['name'] as String, (f['files'] as List).cast<String>(), [
          for (final r in (f['ranges'] as List).cast<List>()) ...r.cast<int>(),
        ]),
    ];

/// Follow the add-on's fonts: read the slice list whenever another version
/// is installed, and log download errors. Returns a function that stops watching.
void Function() watchFonts() {
  String? error;
  void onState() {
    final f = appState.value.fonts;
    final scripts = f?.scripts ?? const <String>[];
    if (!listEquals(_scripts, scripts)) {
      _scripts = scripts;
      _missingScript = _buildScriptPattern(scripts);
      _checkOffer(_seen);
    }
    final e = f?.error;
    if (e != null && e != error) log('fonts: $e');
    error = e;
    final v = f?.version;
    if (v == _version) return;
    _version = v;
    _faces = const [];
    _setFonts();
    if (v != null) _read(v);
  }

  appSteady.addListener(onState);
  return () => appSteady.removeListener(onState);
}

Future<void> _read(String version) async {
  try {
    final faces = _parse(await _file('faces.json').readAsString());
    if (version != _version) return;
    _faces = faces;
    log('fonts: ${faces.length} slices installed');
    _need(_seen);
  } catch (e) {
    log('fonts: $e');
  }
}

Future<void> _loading = Future.value();

/// Load the first slice that covers each of [chars], unless one is loaded already.
void _need(Iterable<int> chars) {
  if (_faces.isEmpty) return;
  final wanted = <_Face>{};
  for (final c in chars) {
    final first = _faceFor(c);
    if (first != null && !first.loaded && !first.loading) wanted.add(first);
  }
  if (wanted.isEmpty) return;
  for (final f in wanted) {
    f.loading = true;
  }
  final faces = _faces, version = _version;
  _loading = _loading.then((_) async {
    var changed = false;
    try {
      for (final f in wanted) {
        if (version != _version) return;
        try {
          final loader = FontLoader(f.name);
          for (final file in f.files) {
            loader.addFont(_file(file).readAsBytes().then(ByteData.sublistView));
          }
          await loader.load();
          if (version != _version) return;
          f.loaded = true;
          changed = true;
        } catch (e) {
          log('fonts: ${f.name}: $e');
        } finally {
          f.loading = false;
        }
      }
      if (changed && identical(faces, _faces)) _setFonts();
    } catch (e) {
      log('fonts: $e');
    } finally {
      for (final f in wanted) {
        f.loading = false;
      }
    }
  });
}

void _setFonts() {
  extraFonts = [
    for (final f in _faces)
      if (f.loaded) f.name,
  ];
  fontsVersion.value++;
}
