// Format items from the server-neutral model for the interface. Server
// strings are read into the model by each server's adapter; this file only
// chooses the wording.

import 'dart:math' as math;

import 'package:oriel_media/oriel_media.dart';

import 'i18n.dart';

// Strip invisible characters used by tools such as Kometa to distinguish
// collection titles, including zero-width and bidirectional marks. Emoji
// variation selectors go too.
final _invisible = RegExp('[\u200B-\u200F\u202A-\u202E\u2060-\u2064\uFE0E\uFE0F\uFEFF]');

// Runs of spaces & line breaks show as one space, as on the page.
final _spaces = RegExp(r'[ \t\n\r\f]+');

String clean(String? text) => (text ?? '').replaceAll(_invisible, '').replaceAll(_spaces, ' ').trim();

/// Oriel's title for a row it knows, such as "Up Next" for On Deck; other
/// rows, including Kometa collections, keep the server's title.
String hubTitle(MediaRow row) => hasText('hub.${row.id}') ? t('hub.${row.id}') : clean(row.title);

/// Milliseconds as hours and minutes, e.g. "1 h 52 min" or "48 min".
String duration(int? ms) {
  if (ms == null || ms <= 0) return '';
  final min = math.max(1, (ms / 60000).round());
  if (min < 60) return t('time.m', {'m': min});
  return min % 60 != 0 ? t('time.hm', {'h': min ~/ 60, 'm': min % 60}) : t('time.h', {'h': min ~/ 60});
}

/// Remaining duration, e.g. "41 min left"; blank for items without progress.
String remaining(Item item) {
  final p = item.position, d = item.duration;
  if (p == null || p == 0 || d == null || d == 0) return '';
  return t('time.left', {'time': duration(d - p < 60000 ? 60000 : d - p)});
}

String seasonCount(Item item) => (item.count ?? 0) > 0 ? t('count.seasons', {'n': item.count!}) : '';

/// Format a critic or audience rating: "84%" for percentage sources, "8.4" for /10 sources.
String ratingText(Rating rating) {
  if (rating.value <= 0) return '';
  if (rating.percent) {
    final pct = (rating.value * 10).round();
    return pct > 0 ? '$pct%' : '';
  }
  return rating.value.toStringAsFixed(1);
}

final _isoDate = RegExp(r'^(\d{4})-(\d{2})-(\d{2})');

/// A YYYY-MM-DD date as "6 Nov 2021"; blank when absent or malformed.
String airDate(String? date) {
  final m = date == null ? null : _isoDate.firstMatch(date);
  if (m == null) return '';
  final months = t('date.months').split(' ');
  final i = int.parse(m[2]!) - 1;
  if (i < 0 || i >= months.length) return '';
  return t('date.day', {'day': int.parse(m[3]!), 'month': months[i], 'year': m[1]!});
}

/// A season's name: Specials for season 0, else the server's title.
String seasonName(Item item) => item.number == 0 ? t('details.specials') : clean(item.title);

/// Local time in 24-hour HH:MM format.
String hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// A playback position as H:MM:SS, or M:SS under an hour.
String clock(double seconds) {
  final s = !seconds.isFinite || seconds < 0 ? 0 : seconds.floor();
  final h = s ~/ 3600, m = (s ~/ 60) % 60, sec = s % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

/// Season and episode code, e.g. "S2 · E5".
String episodeCode(Item item) => item.season?.number != null && item.number != null ? t('episode.code', {'season': item.season!.number!, 'episode': item.number!}) : '';

/// Compact code for button labels, e.g. "S2·E5".
String shortCode(Item item) => item.season?.number != null && item.number != null ? t('episode.codeShort', {'season': item.season!.number!, 'episode': item.number!}) : '';

/// The show title for episodes and seasons, otherwise the item title.
String tileTitle(Item item) => clean(item.kind == Kind.episode || item.kind == Kind.season ? item.show?.title : item.title);

/// Tile caption: episode code with remaining time or title, season title,
/// season or item count, or year with remaining time or duration.
String tileSubtitle(Item item, {bool wide = false, String? title}) {
  final left = remaining(item);
  String join(List<String> parts) => parts.where((p) => p.isNotEmpty).join(' · ');
  switch (item.kind) {
    case Kind.episode:
      return join([episodeCode(item), left.isNotEmpty ? left : clean(title ?? item.title)]);
    case Kind.season:
      return clean(item.title);
    case Kind.show:
      return seasonCount(item);
    case Kind.collection || Kind.playlist:
      return (item.count ?? 0) > 0 ? t('count.items', {'n': item.count!}) : '';
    default:
      return join([if (item.year case final y? when y != 0) '$y', left.isNotEmpty ? left : duration(item.duration)]);
  }
}

/// A playlist's play count says it was played, not that its titles were watched.
bool isWatched(Item item) {
  if (item.kind == Kind.playlist) return false;
  if (item.kind == Kind.show || item.kind == Kind.season) {
    final e = item.episodes;
    return e != null && e.total > 0 && e.watched == e.total;
  }
  return (item.plays ?? 0) > 0 && (item.position ?? 0) == 0;
}

double progress(Item item) {
  final p = item.position, d = item.duration;
  return p != null && p > 0 && d != null && d > 0 ? (p / d).clamp(0, 1).toDouble() : 0;
}

/// Unwatched episodes of a show or season.
int unwatched(Item item) {
  if (item.kind != Kind.show && item.kind != Kind.season) return 0;
  final n = (item.episodes?.total ?? 0) - (item.episodes?.watched ?? 0);
  return n < 0 ? 0 : n;
}

/// Badges for the first version: resolution, dynamic range, then audio codec,
/// spatial format and channels, e.g. 4K · Dolby Vision P8.1 · TrueHD Atmos 7.1.
/// [playing] overrides the server's selected audio flag.
List<String> badges(Item? item, [AudioStream? playing]) {
  final version = item?.versions?.firstOrNull;
  if (version == null) return [];
  final audio = playing ?? version.audio?.where((a) => a.selected).firstOrNull ?? version.audio?.firstOrNull;
  final out = <String>[];
  final res = version.resolution;
  if (res == '4k') {
    out.add('4K');
  } else if (res == '1080' || res == '720') {
    out.add('HD');
  } else if (res != null && res.isNotEmpty) {
    out.add('SD');
  }
  if (version.video != null) out.add(rangeLabel(version.video!));
  final sound = audio != null ? soundLabel(audio) : (version.audio != null ? '' : (version.sound != null ? soundLabel(version.sound!) : ''));
  if (sound.isNotEmpty) out.add(sound);
  return out;
}

/// A version for the Version choice: "4K · Dolby Vision" with
/// "HEVC · 44 Mbps · MKV · 52.1 GB" as its detail.
({String label, String detail}) versionLabel(Version v) {
  final res = v.resolution;
  return (
    label: [res == '4k' ? '4K' : (res == 'sd' ? 'SD' : (res != null ? '${res}p' : '')), v.video != null ? rangeLabel(v.video!) : ''].where((s) => s.isNotEmpty).join(' · '),
    detail: [
      v.videoCodec?.toUpperCase() ?? '',
      v.bitrate != null ? '${(v.bitrate! / 1000).round()} Mbps' : '',
      v.container?.toUpperCase() ?? '',
      v.size != null ? '${(v.size! / 1e9).toStringAsFixed(1)} GB' : '',
    ].where((s) => s.isNotEmpty).join(' · '),
  );
}

String rangeLabel(VideoStream video) => switch (video.range) {
      Range.dv => video.dvProfile == null
          ? 'Dolby Vision'
          : 'Dolby Vision P${video.dvProfile}${(video.dvProfile == 8 || video.dvProfile == 10) && video.dvCompat != null ? '.${video.dvCompat}' : ''}',
      Range.hdr10plus => 'HDR10+',
      Range.hlg => 'HLG',
      Range.hdr10 => 'HDR10',
      Range.sdr => 'SDR',
    };

/// Audio as "TrueHD Atmos 7.1", "DD+ 5.1" or "AAC 2.0".
String soundLabel(Sound s) {
  final codec = s.codec;
  if (codec == null) return '';
  final name = switch (codec.toLowerCase()) {
    'truehd' => s.atmos ? 'TrueHD Atmos' : 'TrueHD',
    'eac3' => s.atmos ? 'DD+ Atmos' : 'DD+',
    'ac3' => 'DD',
    'dca' || 'dca-ma' || 'dts' => s.dtsx ? 'DTS:X' : (s.dtsHd == DtsHd.ma ? 'DTS-HD MA' : (s.dtsHd == DtsHd.hra ? 'DTS-HD HRA' : 'DTS')),
    'pcm' || 'lpcm' => 'PCM',
    'opus' => 'Opus',
    'vorbis' => 'Vorbis',
    _ => codec.toUpperCase(),
  };
  return s.channels != null ? '$name ${s.channels}' : name;
}
