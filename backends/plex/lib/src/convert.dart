// Convert Plex replies into the server-neutral model. Plex's own strings,
// such as audio profiles and display titles, are read here, so the interface
// works on what they mean.

import 'package:oriel_media/oriel_media.dart';

typedef Json = Map<String, dynamic>;

List<Json> _list(Object? v) => [for (final e in (v as List? ?? const [])) e as Json];
String? _str(Object? v) => v?.toString();
int? _int(Object? v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);

const _kinds = {'movie': Kind.movie, 'show': Kind.show, 'season': Kind.season, 'episode': Kind.episode, 'collection': Kind.collection, 'playlist': Kind.playlist, 'clip': Kind.clip};

Item item(Json m) {
  final kind = _kinds[m['type']] ?? Kind.other;
  Ref? show, season;
  if (kind == Kind.episode) {
    if (m['grandparentRatingKey'] != null) show = Ref(_str(m['grandparentRatingKey'])!, title: m['grandparentTitle'] as String? ?? '');
    if (m['parentRatingKey'] != null) season = Ref(_str(m['parentRatingKey'])!, title: m['parentTitle'] as String?, number: _int(m['parentIndex']));
  } else if (kind == Kind.season) {
    if (m['parentRatingKey'] != null) show = Ref(_str(m['parentRatingKey'])!, title: m['parentTitle'] as String? ?? '');
  }
  final leafCount = _int(m['leafCount']);
  final onDeck = (m['OnDeck'] as Map?)?['Metadata'];
  return Item(
    id: _str(m['ratingKey'])!,
    kind: kind,
    title: m['title'] as String? ?? '',
    art: _artwork(m),
    show: show,
    season: season,
    showYear: kind == Kind.season ? _int(m['parentYear']) : null,
    number: _int(m['index']),
    year: _int(m['year']),
    released: m['originallyAvailableAt'] as String?,
    summary: m['summary'] as String?,
    tagline: m['tagline'] as String?,
    studio: m['studio'] as String?,
    ageRating: ageRating(m['contentRating'] as String?),
    audienceRating: (m['audienceRating'] as num?)?.toDouble(),
    duration: _int(m['duration']),
    position: _int(m['viewOffset']),
    plays: _int(m['viewCount']),
    episodes: (kind == Kind.show || kind == Kind.season) && leafCount != null ? Episodes(leafCount, _int(m['viewedLeafCount']) ?? 0) : null,
    count: kind == Kind.show ? _int(m['childCount']) : (kind == Kind.collection || kind == Kind.playlist ? (_int(m['childCount']) ?? leafCount) : null),
    library: _str(m['librarySectionID']),
    genres: m['Genre'] == null ? null : [for (final g in _list(m['Genre'])) g['tag'] as String],
    directors: m['Director'] == null ? null : [for (final d in _list(m['Director'])) d['tag'] as String],
    cast: m['Role'] == null ? null : _list(m['Role']).map(_person).toList(),
    collections: m['Collection'] == null ? null : _list(m['Collection']).map(_tag).toList(),
    guid: m['guid'] as String?,
    versions: m['Media'] == null ? null : _list(m['Media']).map(_version).toList(),
    markers: m['Marker'] == null ? null : _list(m['Marker']).expand(_marker).toList(),
    chapters: m['Chapter'] == null ? null : _list(m['Chapter']).map(_chapter).toList(),
    extras: (m['Extras'] as Map?)?['Metadata'] == null ? null : _list((m['Extras'] as Map)['Metadata']).map(item).toList(),
    next: onDeck is Json ? item(onDeck) : null,
  );
}

Row row(Json hub) => Row(
      id: hub['hubIdentifier'] as String? ?? '',
      title: hub['title'] as String? ?? '',
      type: hub['type'] as String? ?? '',
      items: _list(hub['Metadata']).map(item).toList(),
    );

/// A page of a library listing.
Paged<Item> paged(Json mc) => Paged(_int(mc['totalSize']) ?? _int(mc['size']) ?? 0, _list(mc['Metadata']).map(item).toList());

/// Movie and show libraries; other kinds such as music give null.
Library? library(Json d) {
  final type = d['type'];
  if (type != 'movie' && type != 'show') return null;
  return Library(id: _str(d['key'])!, title: d['title'] as String? ?? '', kind: type == 'movie' ? LibraryKind.movie : LibraryKind.show);
}

ArtRef? _art(Object? v) => v is String && v.isNotEmpty ? ArtRef(v) : null;

Artwork _artwork(Json m) {
  final colors = m['UltraBlurColors'] as Json?;
  final logo = _list(m['Image']).where((i) => i['type'] == 'clearLogo').firstOrNull?['url'];
  return Artwork(
    image: _art(m['thumb']),
    backdrop: _art(m['art']),
    showImage: m['type'] == 'episode' ? _art(m['grandparentThumb']) : (m['type'] == 'season' ? _art(m['parentThumb']) : null),
    showBackdrop: m['type'] == 'episode' ? _art(m['grandparentArt']) : null,
    seasonImage: m['type'] == 'episode' ? _art(m['parentThumb']) : null,
    logo: _art(logo),
    colors: colors == null
        ? null
        : Corners(
            Corners.parseHex(colors['topLeft']),
            Corners.parseHex(colors['topRight']),
            Corners.parseHex(colors['bottomRight']),
            Corners.parseHex(colors['bottomLeft']),
          ),
  );
}

/// "de/12" is Plex's German FSK 12; ratings without a country stay as they are.
AgeRating? ageRating(String? rating) {
  if (rating == null || rating.isEmpty) return null;
  final slash = rating.indexOf('/');
  if (slash < 0) return AgeRating(rating);
  return AgeRating(rating.substring(slash + 1), rating.substring(0, slash));
}

/// A tag's id is the value of its library filter, e.g. 1234 in 'collection=1234'.
String? _filterId(Json t) {
  final filter = t['filter'] as String?;
  if (filter != null) {
    final eq = filter.indexOf('=');
    if (eq >= 0) return filter.substring(eq + 1);
  }
  return _str(t['id']);
}

Tag _tag(Json t) => Tag(t['tag'] as String? ?? '', _filterId(t));

Person _person(Json r) => Person(name: r['tag'] as String? ?? '', id: _filterId(r), role: r['role'] as String?, photo: _art(r['thumb']));

Iterable<Marker> _marker(Json m) sync* {
  final type = m['type'];
  if (type != 'intro' && type != 'credits') return;
  yield Marker(type == 'intro' ? MarkerKind.intro : MarkerKind.credits, _int(m['startTimeOffset']) ?? 0, _int(m['endTimeOffset']) ?? 0, isFinal: m['final'] == true);
}

final _chapterMedia = RegExp(r'^/library/media/(\d+)/');
final _dovi = RegExp(r'dovi|dolby vision', caseSensitive: false);
final _hdr10plus = RegExp(r'hdr10\+', caseSensitive: false);
final _hlg = RegExp('hlg', caseSensitive: false);
final _hdr = RegExp('hdr', caseSensitive: false);
final _atmos = RegExp(r'\batmos\b', caseSensitive: false);
final _dtsx = RegExp('dts:x', caseSensitive: false);
final _channels = RegExp(r'\b(Mono|Stereo|\d\.\d)\b');
final _parenSuffix = RegExp(r'\s*\(.*\)$');
final _parenContent = RegExp(r'\(([^)]*)\)\s*$');

/// Chapter images name the version the times belong to:
/// '/library/media/<mediaId>/chapterImages/<n>'.
Chapter _chapter(Json c) {
  final thumb = c['thumb'] as String?;
  final media = thumb == null ? null : _chapterMedia.firstMatch(thumb)?.group(1);
  return Chapter(start: _int(c['startTimeOffset']) ?? 0, title: c['tag'] as String?, end: _int(c['endTimeOffset']), image: _art(thumb), version: media);
}

Version _version(Json media) {
  final parts = _list(media['Part']);
  final part = parts.firstOrNull;
  final streams = part?['Stream'] == null ? null : _list(part!['Stream']);
  final video = streams?.where((s) => s['streamType'] == 1).firstOrNull;
  return Version(
    id: _str(media['id'])!,
    thumbs: part?['indexes'] == 'sd',
    file: part?['key'] != null ? FileRef(_str(part!['id'])!, part['key'] as String) : null,
    container: media['container'] as String?,
    bitrate: _int(media['bitrate']),
    resolution: _str(media['videoResolution']),
    videoCodec: media['videoCodec'] as String?,
    size: _int(part?['size']),
    duration: _int(media['duration']),
    sound: media['audioCodec'] != null ? _sound(media['audioCodec'] as String, media['audioProfile'] as String?, null, channelLayout(_int(media['audioChannels'])) ?? '') : null,
    video: video == null ? null : _videoStream(video),
    audio: streams?.where((s) => s['streamType'] == 2).map(_audioStream).toList(),
    subtitles: streams?.where((s) => s['streamType'] == 3).map(_subtitleStream).toList(),
  );
}

VideoStream _videoStream(Json s) {
  final r = _range(s);
  return VideoStream(range: r, codec: s['codec'] as String?, dvProfile: r == Range.dv ? _int(s['DOVIProfile']) : null, dvCompat: r == Range.dv ? _int(s['DOVIBLCompatID']) : null);
}

/// Plex flags Dolby Vision & names HDR10+ only in the display title, e.g.
/// "4K DoVi/HDR10+"; the transfer function tells HLG from HDR10.
Range _range(Json video) {
  final title = video['displayTitle'] as String? ?? '';
  if (video['DOVIPresent'] == true || _dovi.hasMatch(title)) return Range.dv;
  if (_hdr10plus.hasMatch(title)) return Range.hdr10plus;
  if (video['colorTrc'] == 'arib-std-b67' || _hlg.hasMatch(title)) return Range.hlg;
  if (video['colorTrc'] == 'smpte2084' || _hdr.hasMatch(title)) return Range.hdr10;
  return Range.sdr;
}

/// [profile] is Plex's codec profile, e.g. "ma + dts:x", "lc" or "dolby truehd
/// + dolby atmos"; [title] is Plex's display title, e.g. "Deutsch (EAC3 5.1 +
/// Atmos)", which names Atmos when the profile doesn't.
Sound _sound(String? codec, String? profile, String? title, String channels) {
  final p = (profile ?? '').toLowerCase();
  final dts = codec == 'dca' || codec == 'dca-ma' || codec == 'dts';
  return Sound(
    codec: codec,
    channels: channels.isEmpty ? null : channels,
    atmos: p.contains('atmos') || _atmos.hasMatch(title ?? ''),
    dtsx: p.contains('dts:x') || _dtsx.hasMatch(title ?? ''),
    dtsHd: dts && (p.contains('ma') || codec == 'dca-ma') ? DtsHd.ma : (dts && p.contains('hra') ? DtsHd.hra : null),
  );
}

/// Plex's display title names the layout, such as "Stereo" or "5.1"; the
/// channel count can be missing for DTS.
String _channelsOf(Json s) {
  final named = _channels.firstMatch(s['displayTitle'] as String? ?? '')?.group(1);
  if (named == 'Mono') return '1.0';
  if (named == 'Stereo') return '2.0';
  return named ?? channelLayout(_int(s['channels'])) ?? '';
}

/// "Deutsch (EAC3 5.1)" names the language, then the format in brackets.
String? _nameOf(Json s) {
  final name = (s['displayTitle'] as String?)?.replaceFirst(_parenSuffix, '');
  return name == null || name.isEmpty ? null : name;
}

String? _formatOf(Json s) =>
    _parenContent.firstMatch(s['displayTitle'] as String? ?? '')?.group(1) ?? (s['codec'] as String?)?.toUpperCase();

AudioStream _audioStream(Json s) {
  final sound = _sound(s['codec'] as String?, s['profile'] as String?, s['displayTitle'] as String?, _channelsOf(s));
  return AudioStream(
    id: _int(s['id'])!,
    selected: s['selected'] == true,
    codec: sound.codec,
    channels: sound.channels,
    atmos: sound.atmos,
    dtsx: sound.dtsx,
    dtsHd: sound.dtsHd,
    index: _int(s['index']),
    language: s['languageTag'] as String? ?? s['languageCode'] as String?,
    name: _nameOf(s),
    title: s['title'] as String?,
    format: _formatOf(s),
  );
}

SubtitleStream _subtitleStream(Json s) => SubtitleStream(
      id: _int(s['id'])!,
      forced: s['forced'] == true,
      hearingImpaired: s['hearingImpaired'] == true,
      selected: s['selected'] == true,
      index: _int(s['index']),
      language: s['languageTag'] as String? ?? s['languageCode'] as String?,
      name: _nameOf(s),
      title: s['title'] as String?,
      codec: s['codec'] as String?,
      file: s['key'] as String?,
    );
