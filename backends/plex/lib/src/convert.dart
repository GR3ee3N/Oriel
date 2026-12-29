// Convert Plex replies into the server-neutral model. Plex's own strings,
// such as audio profiles and display titles, are read here, so the interface
// works on what they mean.

import 'package:oriel_media/oriel_media.dart';

String? _str(Object? v) => v?.toString();

const _kinds = {'movie': Kind.movie, 'show': Kind.show, 'season': Kind.season, 'episode': Kind.episode, 'collection': Kind.collection, 'playlist': Kind.playlist, 'clip': Kind.clip};

Item item(Json m) {
  final kind = _kinds[m['type']] ?? Kind.other;
  Ref? show, season;
  if (kind == Kind.episode) {
    if (m['grandparentRatingKey'] != null) show = Ref(_str(m['grandparentRatingKey'])!, title: m['grandparentTitle'] as String? ?? '');
    if (m['parentRatingKey'] != null) season = Ref(_str(m['parentRatingKey'])!, title: m['parentTitle'] as String?, number: jsonInt(m['parentIndex']));
  } else if (kind == Kind.season) {
    if (m['parentRatingKey'] != null) show = Ref(_str(m['parentRatingKey'])!, title: m['parentTitle'] as String? ?? '');
  }
  final leafCount = jsonInt(m['leafCount']);
  final onDeck = (m['OnDeck'] as Map?)?['Metadata'];
  return Item(
    id: _str(m['ratingKey'])!,
    kind: kind,
    title: m['title'] as String? ?? '',
    art: _artwork(m),
    show: show,
    season: season,
    showYear: kind == Kind.season ? jsonInt(m['parentYear']) : null,
    number: jsonInt(m['index']),
    year: jsonInt(m['year']),
    released: m['originallyAvailableAt'] as String?,
    summary: m['summary'] as String?,
    tagline: m['tagline'] as String?,
    studio: m['studio'] as String?,
    ageRating: ageRating(m['contentRating'] as String?),
    ratings: _ratings(m),
    duration: jsonInt(m['duration']),
    position: jsonInt(m['viewOffset']),
    plays: jsonInt(m['viewCount']),
    episodes: (kind == Kind.show || kind == Kind.season) && leafCount != null ? Episodes(leafCount, jsonInt(m['viewedLeafCount']) ?? 0) : null,
    count: kind == Kind.show ? jsonInt(m['childCount']) : (kind == Kind.collection || kind == Kind.playlist ? (jsonInt(m['childCount']) ?? leafCount) : null),
    library: _str(m['librarySectionID']),
    genres: m['Genre'] == null ? null : [for (final g in jsonList(m['Genre'])) g['tag'] as String],
    directors: m['Director'] == null ? null : [for (final d in jsonList(m['Director'])) d['tag'] as String],
    cast: m['Role'] == null ? null : jsonList(m['Role']).map(_person).toList(),
    collections: m['Collection'] == null ? null : jsonList(m['Collection']).map(_tag).toList(),
    guid: m['guid'] as String?,
    versions: m['Media'] == null ? null : jsonList(m['Media']).map(_version).toList(),
    markers: m['Marker'] == null ? null : jsonList(m['Marker']).expand(_marker).toList(),
    chapters: m['Chapter'] == null ? null : jsonList(m['Chapter']).map(_chapter).toList(),
    extras: (m['Extras'] as Map?)?['Metadata'] == null ? null : jsonList((m['Extras'] as Map)['Metadata']).map(item).toList(),
    next: onDeck is Json ? item(onDeck) : null,
  );
}

Kind? _rowType(Object? raw) => raw == 'mixed' ? null : (_kinds[raw] ?? Kind.other);

MediaRow row(Json hub) => MediaRow(
      id: hub['hubIdentifier'] as String? ?? '',
      title: hub['title'] as String? ?? '',
      type: _rowType(hub['type']),
      items: jsonList(hub['Metadata']).map(item).toList(),
    );

/// A page of a library listing.
Paged<Item> paged(Json mc) => Paged(jsonInt(mc['totalSize']) ?? jsonInt(mc['size']) ?? 0, jsonList(mc['Metadata']).map(item).toList());

/// Movie and show libraries; other kinds such as music give null.
Library? library(Json d) {
  final type = d['type'];
  if (type != 'movie' && type != 'show') return null;
  return Library(id: _str(d['key'])!, title: d['title'] as String? ?? '', kind: type == 'movie' ? LibraryKind.movie : LibraryKind.show);
}

ArtRef? _art(Object? v) => v is String && v.isNotEmpty ? ArtRef(v) : null;

Artwork _artwork(Json m) {
  final colors = m['UltraBlurColors'] as Json?;
  final logo = jsonList(m['Image']).where((i) => i['type'] == 'clearLogo').firstOrNull?['url'];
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

RatingSource _ratingSource(String? image) => switch (image?.trim()) {
      'imdb://image.rating' => RatingSource.imdb,
      'rottentomatoes://image.rating.certified' => RatingSource.rottenCertified,
      'rottentomatoes://image.rating.ripe' => RatingSource.rottenFresh,
      'rottentomatoes://image.rating.rotten' => RatingSource.rottenRotten,
      'rottentomatoes://image.rating.upright' => RatingSource.rottenAudienceFresh,
      'rottentomatoes://image.rating.spilled' => RatingSource.rottenAudienceSpilled,
      'themoviedb://image.rating' => RatingSource.tmdb,
      'thetvdb://image.rating' => RatingSource.tvdb,
      _ => RatingSource.star,
    };

List<Rating> _ratings(Json m) {
  final out = <Rating>[];
  void add(Object? raw, Object? image) {
    final v = (raw as num?)?.toDouble();
    if (v == null || v <= 0) return;
    final source = _ratingSource(image as String?);
    final percent = source != RatingSource.imdb;
    if (percent && (v * 10).round() <= 0) return;
    out.add(Rating(v, source: source, percent: percent));
  }

  add(m['rating'], m['ratingImage']);
  add(m['audienceRating'], m['audienceRatingImage']);
  return out;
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
  final isFinal = m['final'] == true || m['final'] == 1 || m['final'] == '1';
  yield Marker(type == 'intro' ? MarkerKind.intro : MarkerKind.credits, jsonInt(m['startTimeOffset']) ?? 0, jsonInt(m['endTimeOffset']) ?? 0, isFinal: isFinal);
}

final _chapterMedia = RegExp(r'^/library/media/(\d+)/');
final _dovi = RegExp(r'dovi|dolby vision', caseSensitive: false);
final _hdr10plus = RegExp(r'hdr10\+', caseSensitive: false);
final _hlg = RegExp('hlg', caseSensitive: false);
final _hdr = RegExp('hdr', caseSensitive: false);
final _channels = RegExp(r'\b(Mono|Stereo|\d\.\d)\b');
final _parenSuffix = RegExp(r'\s*\(.*\)$');
final _parenContent = RegExp(r'\(([^)]*)\)\s*$');

/// Chapter images name the version the times belong to:
/// '/library/media/<mediaId>/chapterImages/<n>'.
Chapter _chapter(Json c) {
  final thumb = c['thumb'] as String?;
  final media = thumb == null ? null : _chapterMedia.firstMatch(thumb)?.group(1);
  return Chapter(start: jsonInt(c['startTimeOffset']) ?? 0, title: c['tag'] as String?, end: jsonInt(c['endTimeOffset']), image: _art(thumb), version: media);
}

Version _version(Json media) {
  final parts = jsonList(media['Part']);
  final part = parts.firstOrNull;
  final streams = part?['Stream'] == null ? null : jsonList(part!['Stream']);
  final video = streams?.where((s) => s['streamType'] == 1).firstOrNull;
  return Version(
    id: _str(media['id'])!,
    thumbs: part?['indexes'] == 'sd',
    file: part?['key'] != null ? FileRef(_str(part!['id'])!, part['key'] as String) : null,
    container: media['container'] as String?,
    bitrate: jsonInt(media['bitrate']),
    resolution: _str(media['videoResolution']),
    videoCodec: media['videoCodec'] as String?,
    size: jsonInt(part?['size']),
    duration: jsonInt(media['duration']),
    sound: media['audioCodec'] != null ? _sound(media['audioCodec'] as String, media['audioProfile'] as String?, null, channelLayout(jsonInt(media['audioChannels'])) ?? '') : null,
    video: video == null ? null : _videoStream(video),
    audio: streams?.where((s) => s['streamType'] == 2).map(_audioStream).toList(),
    subtitles: streams?.where((s) => s['streamType'] == 3).map(_subtitleStream).toList(),
  );
}

VideoStream _videoStream(Json s) {
  final r = _range(s);
  return VideoStream(range: r, codec: s['codec'] as String?, dvProfile: r == Range.dv ? jsonInt(s['DOVIProfile']) : null, dvCompat: r == Range.dv ? jsonInt(s['DOVIBLCompatID']) : null);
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
  final p = profile ?? '';
  final named = '$p ${title ?? ''}';
  return Sound(
    codec: codec,
    channels: channels.isEmpty ? null : channels,
    atmos: isAtmos(named),
    dtsx: isDtsX(named),
    dtsHd: dtsHdOf(codec, p),
  );
}

/// Plex's display title names the layout, such as "Stereo" or "5.1"; the
/// channel count can be missing for DTS.
String _channelsOf(Json s) {
  final named = _channels.firstMatch(s['displayTitle'] as String? ?? '')?.group(1);
  if (named == 'Mono') return '1.0';
  if (named == 'Stereo') return '2.0';
  return named ?? channelLayout(jsonInt(s['channels'])) ?? '';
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
    id: jsonInt(s['id'])!,
    selected: s['selected'] == true,
    codec: sound.codec,
    channels: sound.channels,
    atmos: sound.atmos,
    dtsx: sound.dtsx,
    dtsHd: sound.dtsHd,
    index: jsonInt(s['index']),
    language: s['languageTag'] as String? ?? s['languageCode'] as String?,
    name: _nameOf(s),
    title: s['title'] as String?,
    format: _formatOf(s),
  );
}

SubtitleStream _subtitleStream(Json s) => SubtitleStream(
      id: jsonInt(s['id'])!,
      forced: s['forced'] == true,
      hearingImpaired: s['hearingImpaired'] == true,
      selected: s['selected'] == true,
      index: jsonInt(s['index']),
      language: s['languageTag'] as String? ?? s['languageCode'] as String?,
      name: _nameOf(s),
      title: s['title'] as String?,
      codec: s['codec'] as String?,
      file: s['key'] as String?,
    );
