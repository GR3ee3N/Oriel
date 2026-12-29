// Convert Jellyfin replies into the server-neutral model. Times arrive in
// ticks, 10,000 per millisecond. Images are referred to as "itemId/Type/tag",
// or "itemId/Chapter/index/tag" for chapter images.

import 'package:oriel_media/oriel_media.dart';

import 'blurhash.dart';

const _kinds = {
  'Movie': Kind.movie,
  'Series': Kind.show,
  'Season': Kind.season,
  'Episode': Kind.episode,
  'BoxSet': Kind.collection,
  'Playlist': Kind.playlist,
  'Trailer': Kind.clip,
  'Video': Kind.clip,
};

int? _ms(Object? ticks) => ticks is num && ticks != 0 ? (ticks / 10000).round() : null;
ArtRef? _ref(Object? id, String type, Object? tag) => id is String && tag is String ? ArtRef('$id/$type/$tag') : null;

/// A release date in the box's own time zone: Jellyfin sends midnight local
/// time of the server as UTC, e.g. "2003-06-04T22:00:00Z" for 5 June.
String? _date(Object? iso) {
  final d = iso is String ? DateTime.tryParse(iso)?.toLocal() : null;
  if (d == null) return null;
  String two(int n) => '$n'.padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

Item item(Json j, [String? library]) {
  final kind = _kinds[j['Type']] ?? Kind.other;
  Ref? show, season;
  if (kind == Kind.episode) {
    if (j['SeriesId'] != null) show = Ref(j['SeriesId'] as String, title: j['SeriesName'] as String? ?? '');
    if (j['SeasonId'] != null) season = Ref(j['SeasonId'] as String, title: j['SeasonName'] as String?, number: jsonInt(j['ParentIndexNumber']));
  } else if (kind == Kind.season && j['SeriesId'] != null) {
    show = Ref(j['SeriesId'] as String, title: j['SeriesName'] as String? ?? '');
  }
  final user = j['UserData'] as Json?;
  Episodes? episodes;
  if (kind == Kind.show || kind == Kind.season) {
    final total = jsonInt(j['RecursiveItemCount']) ?? (kind == Kind.season ? jsonInt(j['ChildCount']) : null);
    if (total != null) episodes = Episodes(total, (total - (jsonInt(user?['UnplayedItemCount']) ?? total)).clamp(0, total));
  }
  final people = j['People'] == null ? null : jsonList(j['People']);
  final id = j['Id'] as String;
  return Item(
    id: id,
    kind: kind,
    title: j['Name'] as String? ?? '',
    art: _artwork(j),
    show: show,
    season: season,
    number: jsonInt(j['IndexNumber']),
    year: jsonInt(j['ProductionYear']),
    released: _date(j['PremiereDate']),
    summary: j['Overview'] as String?,
    tagline: (j['Taglines'] as List?)?.firstOrNull as String?,
    studio: ((j['Studios'] as List?)?.firstOrNull as Map?)?['Name'] as String?,
    ageRating: parseAgeRating(j['OfficialRating'] as String?),
    ratings: _ratings(j),
    duration: _ms(j['RunTimeTicks']),
    position: _ms(user?['PlaybackPositionTicks']),
    plays: user == null ? null : (user['Played'] == true ? ((jsonInt(user['PlayCount']) ?? 0) < 1 ? 1 : jsonInt(user['PlayCount'])) : 0),
    episodes: episodes,
    count: kind == Kind.show || kind == Kind.collection || kind == Kind.playlist ? jsonInt(j['ChildCount']) : null,
    library: library,
    genres: (j['Genres'] as List?)?.cast<String>(),
    directors: people?.where((p) => p['Type'] == 'Director').map((p) => p['Name'] as String).toList(),
    cast: people
        ?.where((p) => p['Type'] == 'Actor' || p['Type'] == 'GuestStar')
        .map((p) => Person(
              id: p['Id'] as String?,
              name: p['Name'] as String? ?? '',
              role: (p['Role'] as String?)?.isNotEmpty == true ? p['Role'] as String : null,
              photo: _ref(p['Id'], 'Primary', p['PrimaryImageTag']),
            ))
        .toList(),
    versions: j['MediaSources'] == null ? null : [for (final s in jsonList(j['MediaSources'])) _version(j, s)],
    chapters: j['Chapters'] == null
        ? null
        : [
            for (final (i, c) in jsonList(j['Chapters']).indexed)
              Chapter(title: c['Name'] as String?, start: _ms(c['StartPositionTicks']) ?? 0, image: c['ImageTag'] != null ? ArtRef('$id/Chapter/$i/${c['ImageTag']}') : null),
          ],
  );
}

List<Rating> _ratings(Json j) {
  final critic = (j['CriticRating'] as num?)?.toDouble();
  final community = (j['CommunityRating'] as num?)?.toDouble();
  return [
    if (critic != null && critic > 0) Rating(critic / 10, source: critic >= 60 ? RatingSource.rottenFresh : RatingSource.rottenRotten, percent: true),
    if (community != null && community > 0) Rating((community * 10).round() / 10, source: RatingSource.star, percent: false),
  ];
}

Artwork _artwork(Json j) {
  final tags = (j['ImageTags'] as Map?) ?? const {};
  final backdropTag = (j['BackdropImageTags'] as List?)?.firstOrNull as String?;
  final parentBackdrop = (j['ParentBackdropImageTags'] as List?)?.firstOrNull as String?;
  final type = j['Type'];
  final episodic = type == 'Episode' || type == 'Season';
  final hashes = ((j['ImageBlurHashes'] as Map?)?['Backdrop'] as Map?) ?? const {};
  final blurHash = hashes[backdropTag ?? parentBackdrop ?? ''];
  return Artwork(
    image: _ref(j['Id'], 'Primary', tags['Primary']),
    backdrop: _ref(j['Id'], 'Backdrop', backdropTag) ?? _ref(j['ParentBackdropItemId'], 'Backdrop', parentBackdrop),
    logo: _ref(j['Id'], 'Logo', tags['Logo']) ?? _ref(j['ParentLogoItemId'], 'Logo', j['ParentLogoImageTag']),
    showImage: episodic ? _ref(j['SeriesId'], 'Primary', j['SeriesPrimaryImageTag']) : null,
    showBackdrop: episodic ? _ref(j['ParentBackdropItemId'], 'Backdrop', parentBackdrop) : null,
    seasonImage: type == 'Episode' ? _ref(j['ParentPrimaryImageItemId'], 'Primary', j['ParentPrimaryImageTag']) : null,
    lazyColors: blurHash is String && blurHash.isNotEmpty ? LazyCorners(() => corners(blurHash)) : null,
  );
}

Version _version(Json j, Json s) {
  final streams = jsonList(s['MediaStreams']);
  final sourceId = s['Id'] as String;
  final video = streams.where((x) => x['Type'] == 'Video').firstOrNull;
  final trickplay = ((j['Trickplay'] as Map?)?[sourceId] as Map?) ?? const {};
  final bitrate = jsonInt(s['Bitrate']);
  return Version(
    id: sourceId,
    thumbs: trickplay.isNotEmpty,
    file: FileRef(sourceId, '/Videos/${j['Id']}/stream?static=true&mediaSourceId=$sourceId'),
    container: (s['Container'] as String?)?.split(',').first,
    bitrate: bitrate != null && bitrate != 0 ? (bitrate / 1000).round() : null,
    size: jsonInt(s['Size']) == 0 ? null : jsonInt(s['Size']),
    duration: _ms(s['RunTimeTicks']),
    video: video == null ? null : _videoStream(video),
    videoCodec: video?['Codec'] as String?,
    resolution: video == null ? null : _resolution(jsonInt(video['Width']) ?? 0, jsonInt(video['Height']) ?? 0),
    audio: [for (final x in streams.where((x) => x['Type'] == 'Audio')) _audioStream(x, jsonInt(s['DefaultAudioStreamIndex']))],
    subtitles: [
      for (final x in streams.where((x) => x['Type'] == 'Subtitle')) _subtitleStream(x, jsonInt(s['DefaultSubtitleStreamIndex']), '/Videos/${j['Id']}/$sourceId/Subtitles'),
    ],
  );
}

/// Wide films are short, so width decides first: 3840×1608 is 4K.
String? _resolution(int w, int h) {
  if (w >= 3200 || h >= 2000) return '4k';
  if (w >= 1800 || h >= 1000) return '1080';
  if (w >= 1200 || h >= 700) return '720';
  return w != 0 || h != 0 ? 'sd' : null;
}

Range _range(Object? type) {
  if (type is String && type.startsWith('DOVI')) return Range.dv;
  return switch (type) { 'HDR10Plus' => Range.hdr10plus, 'HLG' => Range.hlg, 'HDR10' => Range.hdr10, _ => Range.sdr };
}

VideoStream _videoStream(Json s) {
  final range = _range(s['VideoRangeType']);
  final dv = range == Range.dv;
  final profile = jsonInt(s['DvProfile']);
  return VideoStream(
    range: range,
    codec: s['Codec'] as String?,
    dvProfile: dv && profile != 0 ? profile : null,
    dvCompat: dv ? jsonInt(s['DvBlSignalCompatibilityId']) : null,
  );
}

const _layouts = {'mono': '1.0', 'stereo': '2.0'};
final _parenSuffix = RegExp(r'\(.*\)$');
final _layout = RegExp(r'^\d\.\d$');

String? _channels(Json s) {
  final layout = (s['ChannelLayout'] as String?)?.toLowerCase().replaceFirst(_parenSuffix, '');
  if (layout != null && _layouts[layout] != null) return _layouts[layout];
  if (layout != null && _layout.hasMatch(layout)) return layout;
  return channelLayout(jsonInt(s['Channels']));
}

AudioStream _audioStream(Json s, int? preferred) {
  // The profile names extensions, e.g. "DTS-HD MA + DTS:X" or
  // "Dolby TrueHD + Dolby Atmos"; the file's own title sometimes does instead.
  final profile = s['Profile'] as String? ?? '';
  final named = '$profile ${s['Title'] ?? ''}';
  final c = normalizeCodec(s['Codec']);
  final layout = _channels(s);
  final index = jsonInt(s['Index'])!;
  return AudioStream(
    // Shift stream index by 1 so FFmpeg stream 0 does not collide with the "none" sentinel (0).
    id: index + 1,
    index: index,
    atmos: isAtmos(named),
    dtsx: isDtsX(named),
    selected: index == preferred,
    codec: c,
    channels: layout,
    dtsHd: dtsHdOf(c, profile),
    language: cleanLanguageTag(s['Language']),
    title: (s['Title'] as String?)?.isNotEmpty == true ? s['Title'] as String : null,
    format: c == null ? null : [c == 'dca' ? 'DTS' : c.toUpperCase(), ?layout].join(' '),
  );
}

/// [files] is where the version's subtitle files are served; Kodi loads a
/// file of the track's own format.
SubtitleStream _subtitleStream(Json s, int? preferred, String files) {
  final index = jsonInt(s['Index'])!;
  final c = normalizeCodec(s['Codec']);
  return SubtitleStream(
    // Shift stream index by 1 so FFmpeg stream 0 does not collide with subtitles off (0).
    id: index + 1,
    index: index,
    forced: s['IsForced'] == true,
    hearingImpaired: s['IsHearingImpaired'] == true,
    selected: index == preferred,
    language: cleanLanguageTag(s['Language']),
    title: (s['Title'] as String?)?.isNotEmpty == true ? s['Title'] as String : null,
    codec: c,
    file: s['IsExternal'] == true ? '$files/$index/0/Stream.${c ?? 'srt'}' : null,
  );
}
