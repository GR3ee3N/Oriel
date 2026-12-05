// A version's streams as Kodi's track indexes. Embedded streams are grouped
// by kind and sorted by their container index. Sidecar subtitles have a
// file and load by URL.
//
// Kodi can list external subtitles before embedded ones. After playback
// starts, a unique match in Kodi's reported list confirms the subtitle
// index; container order is the fallback when the match is missing or
// ambiguous.

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../i18n.dart';

class Track {
  const Track({required this.id, required this.label, required this.detail, required this.kodi, this.file, required this.selected, this.audio, this.subtitle});

  /// The server's stream id; 0 turns subtitles off.
  final int id;
  final String label, detail;

  /// Index within Kodi's tracks of this kind; -1 for off or sidecar subtitles.
  final int kodi;

  /// Server path for a sidecar subtitle file.
  final String? file;
  final bool selected;
  final AudioStream? audio;
  final SubtitleStream? subtitle;

  Track withDetail(String d) => Track(id: id, label: label, detail: d, kodi: kodi, file: file, selected: selected, audio: audio, subtitle: subtitle);
}

// English names for the languages servers tag most; others use the
// server's own name for the track.
const _languages = {
  'ar': 'Arabic', 'bg': 'Bulgarian', 'ca': 'Catalan', 'cs': 'Czech', 'da': 'Danish', 'de': 'German', 'el': 'Greek',
  'en': 'English', 'es': 'Spanish', 'et': 'Estonian', 'fa': 'Persian', 'fi': 'Finnish', 'fil': 'Filipino', 'fr': 'French',
  'he': 'Hebrew', 'hi': 'Hindi', 'hr': 'Croatian', 'hu': 'Hungarian', 'id': 'Indonesian', 'is': 'Icelandic', 'it': 'Italian',
  'ja': 'Japanese', 'ko': 'Korean', 'lt': 'Lithuanian', 'lv': 'Latvian', 'ms': 'Malay', 'nb': 'Norwegian Bokmål',
  'nl': 'Dutch', 'no': 'Norwegian', 'pl': 'Polish', 'pt': 'Portuguese', 'pt-br': 'Brazilian Portuguese', 'ro': 'Romanian',
  'ru': 'Russian', 'sk': 'Slovak', 'sl': 'Slovenian', 'sr': 'Serbian', 'sv': 'Swedish', 'ta': 'Tamil', 'te': 'Telugu',
  'th': 'Thai', 'tr': 'Turkish', 'uk': 'Ukrainian', 'vi': 'Vietnamese', 'zh': 'Chinese', 'zh-hans': 'Simplified Chinese',
  'zh-hant': 'Traditional Chinese', 'es-419': 'Latin American Spanish', 'fr-ca': 'Canadian French',
};

String _language(String? tag, String? name) {
  if (tag != null) {
    final lower = tag.toLowerCase();
    final known = _languages[lower] ?? _languages[lower.split('-').first];
    if (known != null) return known;
  }
  return (name?.isNotEmpty ?? false) ? name! : t('track.unknown');
}

final _nonAlnum = RegExp('[^a-z0-9]');
String _plain(String s) => s.toLowerCase().replaceAll(_nonAlnum, '');

// The server's format summary with the track title, unless the title
// already contains it, e.g. "TrueHD 7.1 (Atmos)".
String _audioDetail(AudioStream s) {
  final format = s.format ?? '';
  final title = s.title;
  if (title != null && _plain(title).startsWith(_plain(format))) return title;
  return [format, title ?? ''].where((x) => x.isNotEmpty).join(' · ');
}

String _subtitleDetail(SubtitleStream s) => [
      s.forced ? t('track.forced') : '',
      s.hearingImpaired ? t('track.sdh') : '',
      s.title ?? '',
      s.codec?.toUpperCase() ?? '',
      s.file != null ? t('track.file') : '',
    ].where((x) => x.isNotEmpty).join(' · ');

/// Append file track numbers to otherwise identical labels.
List<Track> _distinct(List<Track> tracks) {
  String key(Track x) => '${x.label}|${x.detail}';
  final seen = <String, int>{};
  for (final x in tracks) {
    seen[key(x)] = (seen[key(x)] ?? 0) + 1;
  }
  return [
    for (final (i, x) in tracks.indexed)
      (seen[key(x)] ?? 0) > 1 ? x.withDetail([x.detail, t('track.number', {'n': i + 1})].where((d) => d.isNotEmpty).join(' · ')) : x,
  ];
}

int _byIndex(int? a, int? b) => (a ?? 0) - (b ?? 0);

List<Track> audioTracks(Version version) {
  final streams = [...?version.audio]..sort((a, b) => _byIndex(a.index, b.index));
  return _distinct([
    for (final (i, s) in streams.indexed) Track(id: s.id, label: _language(s.language, s.name), detail: _audioDetail(s), kodi: i, selected: s.selected, audio: s),
  ]);
}

List<Track> subtitleTracks(Version version) {
  final subs = version.subtitles ?? const <SubtitleStream>[];
  final embedded = subs.where((s) => s.file == null).toList()..sort((a, b) => _byIndex(a.index, b.index));
  final files = subs.where((s) => s.file != null);
  return _distinct([
    for (final (i, s) in embedded.indexed) Track(id: s.id, label: _language(s.language, s.name), detail: _subtitleDetail(s), kodi: i, selected: s.selected, subtitle: s),
    for (final s in files) Track(id: s.id, label: _language(s.language, s.name), detail: _subtitleDetail(s), kodi: -1, file: s.file, selected: s.selected),
  ]);
}

Track subtitlesOff() => Track(id: 0, label: t('details.subtitlesOff'), detail: '', kodi: -1, selected: false);

/// Kodi's and the server's language tags such as "de" and "pt-BR".
bool _sameLanguage(String kodi, SubtitleStream s) => kodi.split('-').first.toLowerCase() == (s.language ?? '').split('-').first.toLowerCase();

/// Match an embedded subtitle to exactly one Kodi track. Kodi reports the
/// stream title as its name and doesn't report the codec.
int? kodiSubtitle(Track track, List<SubtitleTrack> kodi) {
  final s = track.subtitle;
  if (s == null || track.file != null) return null;
  final matches = kodi.where((k) => _sameLanguage(k.language, s) && k.forced == s.forced && k.impaired == s.hearingImpaired && k.name == (s.title ?? '')).toList();
  return matches.length == 1 ? matches.single.index : null;
}
