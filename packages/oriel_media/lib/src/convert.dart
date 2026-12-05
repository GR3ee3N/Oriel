// Helpers the server adapters share when they convert replies into the model.

import 'dart:math';

import 'model.dart';

typedef Json = Map<String, dynamic>;

List<Json> jsonList(Object? v) => [for (final e in (v as List? ?? const [])) e as Json];

int? jsonInt(Object? v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);

const _codecs = {
  'subrip': 'srt',
  'hdmv_pgs_subtitle': 'pgs',
  'pgssub': 'pgs',
  'dvdsub': 'vobsub',
  'dvbsub': 'dvb',
  'dts': 'dca',
};

/// Map backend codec aliases to FFmpeg names as the interface uses them.
String? normalizeCodec(Object? c) => c is String && c.isNotEmpty ? _codecs[c.toLowerCase()] ?? c.toLowerCase() : null;

const _layouts = {1: '1.0', 2: '2.0', 6: '5.1', 7: '6.1', 8: '7.1'};

/// The layout for a channel count, such as '5.1' for 6; other counts read
/// "<n> ch". Null when there are none.
String? channelLayout(int? channels) {
  if (channels == null || channels == 0) return null;
  return _layouts[channels] ?? '$channels ch';
}

/// ISO 639-2 codes, both forms, and the two-letter tags Kodi and the
/// interface use for them.
const _languages = {
  'ara': 'ar', 'bul': 'bg', 'cat': 'ca', 'ces': 'cs', 'cze': 'cs', 'chi': 'zh', 'zho': 'zh', 'dan': 'da',
  'deu': 'de', 'ger': 'de', 'ell': 'el', 'gre': 'el', 'eng': 'en', 'est': 'et', 'eus': 'eu', 'baq': 'eu',
  'fas': 'fa', 'per': 'fa', 'fin': 'fi', 'fra': 'fr', 'fre': 'fr', 'glg': 'gl', 'heb': 'he', 'hin': 'hi',
  'hrv': 'hr', 'hun': 'hu', 'ind': 'id', 'isl': 'is', 'ice': 'is', 'ita': 'it', 'jpn': 'ja', 'kor': 'ko',
  'lav': 'lv', 'lit': 'lt', 'msa': 'ms', 'may': 'ms', 'nld': 'nl', 'dut': 'nl', 'nob': 'nb', 'nno': 'nn',
  'nor': 'no', 'pol': 'pl', 'por': 'pt', 'ron': 'ro', 'rum': 'ro', 'rus': 'ru', 'slk': 'sk', 'slo': 'sk',
  'slv': 'sl', 'spa': 'es', 'srp': 'sr', 'swe': 'sv', 'tam': 'ta', 'tel': 'te', 'tha': 'th', 'tur': 'tr',
  'ukr': 'uk', 'vie': 'vi', 'ben': 'bn',
};

final _deRating = RegExp(r'^(?:FSK|DE)-?(\d+)$', caseSensitive: false);
final _naturalParts = RegExp(r'\d+|\D+');
final _localIpv4 = RegExp(r'^(10|127)\.|^192\.168\.|^169\.254\.|^172\.(1[6-9]|2\d|3[01])\.');
final _localIpv6 = RegExp(r'^(::1$|fe[89ab][0-9a-f]:|f[cd][0-9a-f]{2}:)', caseSensitive: false);
final _trailingSlashes = RegExp(r'/+$');
final _httpScheme = RegExp(r'^https?://', caseSensitive: false);
final _portSuffix = RegExp(r':\d+$');

final _atmos = RegExp(r'\batmos\b', caseSensitive: false);
final _dtsx = RegExp('dts:x', caseSensitive: false);
final _dtsMa = RegExp(r'\bma\b', caseSensitive: false);
final _dtsHra = RegExp(r'\bhra\b', caseSensitive: false);

bool isAtmos(String text) => _atmos.hasMatch(text);
bool isDtsX(String text) => _dtsx.hasMatch(text);

DtsHd? dtsHdOf(String? codec, String profile) {
  final dts = codec == 'dca' || codec == 'dca-ma' || codec == 'dts';
  if (!dts) return null;
  if (codec == 'dca-ma' || _dtsMa.hasMatch(profile)) return DtsHd.ma;
  if (_dtsHra.hasMatch(profile)) return DtsHd.hra;
  return null;
}

/// A track language as the interface uses it: ISO 639-2 codes become their
/// two-letter tags; other codes stay as they are.
String languageTag(String code) => _languages[code.toLowerCase()] ?? code;

/// Normalize a language code, returning null for missing or undetermined values.
String? cleanLanguageTag(Object? code) {
  if (code is! String) return null;
  final trimmed = code.trim();
  if (trimmed.isEmpty) return null;
  final lower = trimmed.toLowerCase();
  if (lower == 'und' || lower == 'unknown') return null;
  return languageTag(trimmed);
}

/// "FSK-16" and "DE-16" are German ratings; others, such as "PG-13" or
/// "TV-14", stay as they are.
AgeRating? parseAgeRating(String? rating) {
  if (rating == null || rating.isEmpty) return null;
  final de = _deRating.firstMatch(rating);
  return de != null ? AgeRating(de[1]!, 'de') : AgeRating(rating);
}

/// "FSK 12" for German ratings; others show the bare value such as "PG-13".
String ageRatingLabel(AgeRating? rating) => rating == null ? '' : (rating.country == 'de' ? 'FSK ${rating.value}' : rating.value);

/// Text order with digit runs compared as numbers, so "FSK 6" comes before "FSK 18".
int compareNatural(String a, String b) {
  final x = _naturalParts.allMatches(a.toLowerCase()).map((m) => m[0]!).toList();
  final y = _naturalParts.allMatches(b.toLowerCase()).map((m) => m[0]!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final m = int.tryParse(x[i]), n = int.tryParse(y[i]);
    final c = m != null && n != null ? m.compareTo(n) : x[i].compareTo(y[i]);
    if (c != 0) return c;
  }
  return x.length.compareTo(y.length);
}

/// One kind, or null when empty or mixed.
Kind? rowType(List<Item> items) => items.isNotEmpty && items.every((i) => i.kind == items.first.kind) ? items.first.kind : null;

/// A row of items, typed by what it holds.
MediaRow rowOf(String id, String title, List<Item> items) => MediaRow(id: id, title: title, type: rowType(items), items: items);

/// Whether a server's host is on the box's own network, which selects the
/// local playback quality.
bool isLocalHost(String host) {
  var h = host.toLowerCase();
  if (h.startsWith('[') && h.endsWith(']')) h = h.substring(1, h.length - 1);
  final zone = h.indexOf('%');
  if (zone >= 0) h = h.substring(0, zone);
  return h == 'localhost' || h.endsWith('.local') || _localIpv4.hasMatch(h) || _localIpv6.hasMatch(h);
}

/// Addresses to try for what the user typed: as given with a scheme,
/// otherwise HTTPS, then HTTP on the server's own [port].
List<String> addressCandidates(String text, int port) {
  final typed = text.trim().replaceFirst(_trailingSlashes, '');
  if (_httpScheme.hasMatch(typed)) return [typed];
  final slash = typed.indexOf('/');
  final authority = slash < 0 ? typed : typed.substring(0, slash);
  final path = slash < 0 ? '' : typed.substring(slash);
  final bareIpv6 = !authority.startsWith('[') && authority.indexOf(':') != authority.lastIndexOf(':');
  if (bareIpv6) return ['https://[$authority]$path', 'http://[$authority]:$port$path', 'http://[$authority]$path'];
  if (_portSuffix.hasMatch(authority)) return ['http://$typed', 'https://$typed'];
  return ['https://$typed', 'http://$authority:$port$path', 'http://$typed'];
}

/// A copy of [list] in random order.
List<T> shuffle<T>(List<T> list) => List.of(list)..shuffle(Random());
