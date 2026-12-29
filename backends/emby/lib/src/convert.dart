// Convert Emby replies into the server-neutral model. Times arrive in ticks,
// 10,000 per millisecond. Images are referred to as "itemId/Type/tag", or
// "itemId/Chapter/index/tag" for chapter images.

import 'package:oriel_media/oriel_media.dart';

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
ArtRef? _ref(Object? id, String type, Object? tag) => id != null && tag is String && tag.isNotEmpty ? ArtRef('$id/$type/$tag') : null;
String? _text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

/// A release date. Emby sends midnight as UTC, in some versions the server's
/// own midnight, so the date is the one at the nearest midnight.
String? _date(Object? iso) {
  final d = iso is String ? DateTime.tryParse(iso)?.toUtc().add(const Duration(hours: 12)) : null;
  if (d == null) return null;
  String two(int n) => '$n'.padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

/// Episodes the server knows of but has no file for.
bool missing(Json j) => j['Type'] == 'Episode' && j['LocationType'] == 'Virtual';

Item item(Json j, [String? library]) {
  final kind = _kinds[j['Type']] ?? Kind.other;
  Ref? show, season;
  if (kind == Kind.episode) {
    if (j['SeriesId'] != null) show = Ref('${j['SeriesId']}', title: j['SeriesName'] as String? ?? '');
    if (j['SeasonId'] != null) season = Ref('${j['SeasonId']}', title: j['SeasonName'] as String?, number: jsonInt(j['ParentIndexNumber']));
  } else if (kind == Kind.season && j['SeriesId'] != null) {
    show = Ref('${j['SeriesId']}', title: j['SeriesName'] as String? ?? '');
  }
  final user = j['UserData'] as Json?;
  Episodes? episodes;
  if (kind == Kind.show || kind == Kind.season) {
    final total = jsonInt(j['RecursiveItemCount']) ?? (kind == Kind.season ? jsonInt(j['ChildCount']) : null);
    if (total != null) episodes = Episodes(total, (total - (jsonInt(user?['UnplayedItemCount']) ?? total)).clamp(0, total));
  }
  final people = j['People'] == null ? null : jsonList(j['People']);
  final duration = _ms(j['RunTimeTicks']);
  final sources = j['MediaSources'] == null ? null : jsonList(j['MediaSources']);
  final markers = sources == null || sources.isEmpty ? const <Marker>[] : _markers(jsonList(sources.first['Chapters'] ?? j['Chapters']), _ms(sources.first['RunTimeTicks']) ?? duration ?? 0);
  return Item(
    id: '${j['Id']}',
    kind: kind,
    title: j['Name'] as String? ?? '',
    art: _artwork(j),
    show: show,
    season: season,
    number: jsonInt(j['IndexNumber']),
    year: jsonInt(j['ProductionYear']),
    released: _date(j['PremiereDate']),
    summary: _text(j['Overview']),
    tagline: _text((j['Taglines'] as List?)?.firstOrNull),
    studio: ((j['Studios'] as List?)?.firstOrNull as Map?)?['Name'] as String?,
    ageRating: parseAgeRating(j['OfficialRating'] as String?),
    ratings: _ratings(j),
    duration: duration,
    position: _ms(user?['PlaybackPositionTicks']),
    plays: user == null ? null : (user['Played'] == true ? ((jsonInt(user['PlayCount']) ?? 0) < 1 ? 1 : jsonInt(user['PlayCount'])) : 0),
    episodes: episodes,
    count: kind == Kind.show || kind == Kind.collection || kind == Kind.playlist ? jsonInt(j['ChildCount']) : null,
    library: library,
    genres: (j['Genres'] as List?)?.cast<String>(),
    directors: people?.where((p) => p['Type'] == 'Director').map((p) => p['Name'] as String? ?? '').toList(),
    cast: people
        ?.where((p) => p['Type'] == 'Actor' || p['Type'] == 'GuestStar')
        .map((p) => Person(
              id: p['Id'] == null ? null : '${p['Id']}',
              name: p['Name'] as String? ?? '',
              role: _text(p['Role']),
              photo: _ref(p['Id'], 'Primary', p['PrimaryImageTag']),
            ))
        .toList(),
    versions: sources == null ? null : [for (final s in sources) _version(j, s)],
    chapters: sources == null ? null : [for (final s in sources) ..._chapters(j, s)],
    markers: markers.isEmpty ? null : markers,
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
  final backdropTag = (j['BackdropImageTags'] as List?)?.firstOrNull;
  final parentBackdrop = (j['ParentBackdropImageTags'] as List?)?.firstOrNull;
  final type = j['Type'];
  final episodic = type == 'Episode' || type == 'Season';
  final parent = _ref(j['ParentBackdropItemId'], 'Backdrop', parentBackdrop);
  return Artwork(
    image: _ref(j['Id'], 'Primary', tags['Primary']),
    backdrop: _ref(j['Id'], 'Backdrop', backdropTag) ?? parent,
    logo: _ref(j['Id'], 'Logo', tags['Logo']) ?? _ref(j['ParentLogoItemId'], 'Logo', j['ParentLogoImageTag']),
    showImage: episodic ? _ref(j['SeriesId'], 'Primary', j['SeriesPrimaryImageTag']) : null,
    showBackdrop: episodic ? parent : null,
  );
}

/// The item a version's file belongs to: each version can be an item of its own.
String _owner(Json j, Json source) => '${source['ItemId'] ?? j['Id']}';

/// Emby lists intro & credits times among the chapters.
bool _isChapter(Json c) => (c['MarkerType'] ?? 'Chapter') == 'Chapter';

List<Chapter> _chapters(Json j, Json source) => [
      for (final (i, c) in jsonList(source['Chapters']).indexed)
        if (_isChapter(c))
          Chapter(
            title: c['Name'] as String?,
            start: _ms(c['StartPositionTicks']) ?? 0,
            image: c['ImageTag'] is String && (c['ImageTag'] as String).isNotEmpty ? ArtRef('${_owner(j, source)}/Chapter/${jsonInt(c['ChapterIndex']) ?? i}/${c['ImageTag']}') : null,
            version: source['Id'] as String,
          ),
    ];

/// The intro between its two markers, and the credits from theirs to the end.
List<Marker> _markers(List<Json> chapters, int duration) {
  int? at(String type) {
    final c = chapters.where((c) => c['MarkerType'] == type).firstOrNull;
    return c == null ? null : _ms(c['StartPositionTicks']) ?? 0;
  }

  final from = at('IntroStart'), to = at('IntroEnd'), credits = at('CreditsStart');
  return [
    if (from != null && to != null && to > from) Marker(MarkerKind.intro, from, to),
    if (credits != null && duration > credits) Marker(MarkerKind.credits, credits, duration, isFinal: true),
  ];
}

Version _version(Json j, Json s) {
  final streams = jsonList(s['MediaStreams']);
  final sourceId = s['Id'] as String;
  final owner = _owner(j, s);
  final video = streams.where((x) => x['Type'] == 'Video').firstOrNull;
  final bitrate = jsonInt(s['Bitrate']);
  final files = '/Videos/$owner/${Uri.encodeComponent(sourceId)}/Subtitles';
  return Version(
    id: sourceId,
    // Emby doesn't say whether a title has previews; loading them tells.
    thumbs: true,
    file: FileRef(owner, '/Videos/$owner/stream?Static=true&MediaSourceId=${Uri.encodeQueryComponent(sourceId)}'),
    container: (s['Container'] as String?)?.split(',').first,
    bitrate: bitrate != null && bitrate != 0 ? (bitrate / 1000).round() : null,
    size: jsonInt(s['Size']) == 0 ? null : jsonInt(s['Size']),
    duration: _ms(s['RunTimeTicks']),
    video: video == null ? null : _videoStream(video),
    videoCodec: normalizeCodec(video?['Codec']),
    resolution: video == null ? null : _resolution(jsonInt(video['Width']) ?? 0, jsonInt(video['Height']) ?? 0),
    audio: [for (final x in streams.where((x) => x['Type'] == 'Audio')) _audioStream(x, jsonInt(s['DefaultAudioStreamIndex']))],
    subtitles: [
      // Closed captions inside the video aren't a track Kodi can select.
      for (final x in streams.where((x) => x['Type'] == 'Subtitle' && x['SubtitleLocationType'] != 'VideoSideData')) _subtitleStream(x, jsonInt(s['DefaultSubtitleStreamIndex']), files),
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

Range _range(Json s) => switch (s['ExtendedVideoType']) {
      'DolbyVision' => Range.dv,
      'Hdr10Plus' => Range.hdr10plus,
      'HyperLogGamma' => Range.hlg,
      'Hdr10' => Range.hdr10,
      _ => Range.sdr,
    };

/// Dolby Vision's profile and compatibility, e.g. "DoviProfile81" for 8.1.
final _dovi = RegExp(r'^DoviProfile(\d)(\d)$');

VideoStream _videoStream(Json s) {
  final range = _range(s);
  final profile = range == Range.dv ? _dovi.firstMatch('${s['ExtendedVideoSubType']}') : null;
  return VideoStream(
    range: range,
    codec: normalizeCodec(s['Codec']),
    dvProfile: profile == null ? null : int.parse(profile[1]!),
    dvCompat: profile == null ? null : int.parse(profile[2]!),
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
  // The profile names extensions, e.g. "DTS-HD MA + DTS:X"; the server's or
  // the file's own title sometimes does instead.
  final profile = s['Profile'] as String? ?? '';
  final named = '$profile ${s['DisplayTitle'] ?? ''} ${s['Title'] ?? ''}';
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
    name: _text(s['DisplayLanguage']),
    title: _text(s['Title']),
    format: c == null ? null : [c == 'dca' ? 'DTS' : c.toUpperCase(), ?layout].join(' '),
  );
}

/// [files] is where the version's subtitle files are served; Kodi loads a
/// file of the track's own format.
SubtitleStream _subtitleStream(Json s, int? preferred, String files) {
  final index = jsonInt(s['Index'])!;
  final c = normalizeCodec(s['Codec']);
  final format = c == 'webvtt' ? 'vtt' : (c ?? 'srt');
  return SubtitleStream(
    // Shift stream index by 1 so FFmpeg stream 0 does not collide with subtitles off (0).
    id: index + 1,
    index: index,
    forced: s['IsForced'] == true,
    hearingImpaired: s['IsHearingImpaired'] == true,
    selected: index == preferred,
    language: cleanLanguageTag(s['Language']),
    name: _text(s['DisplayLanguage']),
    title: _text(s['Title']),
    codec: c,
    file: s['IsExternal'] == true ? '$files/$index/0/Stream.$format' : null,
  );
}
