// Convert Silo replies into the server-neutral model. Times arrive in
// seconds, runtimes in minutes. Images are referred to by their signed URL
// and ThumbHash (api.dart).
//
// Silo's episode cards name their season by number only, so a season's id
// here is its show's id and number, "<show>~<number>"; the provider turns
// it back into Silo's own when it asks the server.

import 'package:oriel_media/oriel_media.dart';

import 'api.dart';
import 'client.dart';
import 'thumbhash.dart';

List<Json> jsonList(Object? v) => [for (final e in (v as List? ?? const [])) e as Json];
int? _int(Object? v) => v is num ? v.toInt() : null;
String? _text(Object? v) => v is String && v.isNotEmpty ? v : null;

const _kinds = {'movie': Kind.movie, 'series': Kind.show, 'season': Kind.season, 'episode': Kind.episode};

int? _ms(Object? seconds) => seconds is num && seconds != 0 ? (seconds * 1000).round() : null;
String? _day(Object? v) => v is String && v.isNotEmpty ? (v.length > 10 ? v.substring(0, 10) : v) : null;
int? _minutes(Object? m) => m is num && m != 0 ? (m * 60000).round() : null;

/// The id of a show's season, as the model uses it.
String seasonId(String show, int number) => '$show~$number';

/// A season id's show and number; null for other ids.
({String show, int number})? seasonOf(String id) {
  final at = id.lastIndexOf('~');
  final number = at > 0 ? int.tryParse(id.substring(at + 1)) : null;
  return number == null ? null : (show: id.substring(0, at), number: number);
}

/// A track or catalog language; Silo sends BCP 47 tags, older scans ISO 639-2.
String? _language(Object? code) => code is! String || code.isEmpty || code == 'und' ? null : languageTag(code);

Episodes? _rollup(Json? r) => r == null ? null : Episodes((_int(r['watched_count']) ?? 0) + (_int(r['unplayed_count']) ?? 0), _int(r['watched_count']) ?? 0);

/// A card from a listing, row or search, or a title's details.
Item item(Json j, [String? library]) {
  final kind = _kinds[j['type']] ?? Kind.other;
  final series = j['series_id'] as String?;
  final seasonNumber = _int(j['season_number']);
  final user = j['user_state'] as Json?;
  final detail = j.containsKey('versions');
  final rollup = detail ? j['user_data'] as Json? : null;
  final rating = (j['rating_imdb'] ?? j['rating_tmdb']) as num?;
  var plays = user == null ? null : (user['played'] == true ? 1 : 0);
  var position = _ms(j['position_seconds']);
  Episodes? episodes;
  if ((kind == Kind.show || kind == Kind.season) && user?['unplayed_count'] != null) {
    final watched = _int(user!['watched_count']) ?? 0;
    episodes = Episodes(watched + _int(user['unplayed_count'])!, watched);
  }
  if (rollup != null) {
    plays = rollup['played'] == true ? 1 : 0;
    if (_ms(rollup['position_seconds']) != null && (kind == Kind.movie || kind == Kind.episode)) position = _ms(rollup['position_seconds']);
    if (kind == Kind.show || kind == Kind.season) episodes = _rollup(rollup);
  }
  final versions = detail ? jsonList(j['versions']) : const <Json>[];
  final first = versions.firstOrNull;
  final duration = _minutes(j['runtime']) ?? _ms(j['duration_seconds']);
  List<Marker>? markers;
  if (first != null) {
    final length = _ms(first['duration']) ?? duration ?? 0;
    markers = [?_marker(MarkerKind.intro, first['intro'] ?? j['intro'], length), ?_marker(MarkerKind.credits, first['credits'] ?? j['credits'], length)];
    if (markers.isEmpty) markers = null;
  }
  final genres = (j['genres'] as List?)?.cast<String>();
  return Item(
    id: kind == Kind.season && series != null && seasonNumber != null ? seasonId(series, seasonNumber) : j['content_id'] as String,
    kind: kind,
    title: j['title'] as String? ?? '',
    art: _artwork(j),
    show: (kind == Kind.episode || kind == Kind.season) && series != null ? Ref(series, title: j['series_title'] as String? ?? '') : null,
    season: kind == Kind.episode && series != null && seasonNumber != null ? Ref(seasonId(series, seasonNumber), number: seasonNumber) : null,
    number: kind == Kind.episode ? _int(j['episode_number']) : (kind == Kind.season ? seasonNumber : null),
    year: _int(j['year']),
    released: _day(j['release_date']),
    summary: j['overview'] as String?,
    tagline: detail ? j['tagline'] as String? : null,
    studio: (j['studios'] as List?)?.firstOrNull as String?,
    ageRating: parseAgeRating(j['content_rating'] as String?),
    audienceRating: rating != null && rating != 0 ? (rating * 10).round() / 10 : null,
    duration: duration,
    position: position,
    plays: plays,
    episodes: episodes,
    count: detail && kind == Kind.show ? _int(j['season_count']) : null,
    library: library,
    genres: genres == null || genres.isEmpty ? null : genres,
    directors: detail ? [for (final c in jsonList(j['crew'])) if (c['job'] == 'Director') c['name'] as String] : null,
    cast: detail
        ? [
            for (final c in jsonList(j['cast']))
              Person(id: c['person_id'] as String?, name: c['name'] as String? ?? '', role: _text(c['character']), photo: art(c['photo_url'], c['photo_thumbhash'])),
          ]
        : null,
    versions: versions.isEmpty ? null : versions.map(_fileVersion).toList(),
    markers: markers,
    chapters: first?['chapters'] == null
        ? null
        : [
            for (final c in jsonList(first!['chapters']))
              Chapter(
                title: c['title'] as String?,
                start: ((c['start_seconds'] as num? ?? 0) * 1000).round(),
                end: _ms(c['end_seconds']),
                image: art(c['thumbnail_url'], c['thumbnail_thumbhash']),
                version: first['file_id'] as String?,
              ),
          ],
    extras: detail && j['extras'] != null
        ? [
            for (final x in jsonList(j['extras']))
              Item(
                id: x['content_id'] as String,
                kind: Kind.clip,
                title: x['title'] as String? ?? x['kind'] as String? ?? '',
                duration: _ms(x['duration_seconds']),
                art: Artwork(image: art(x['still_url'], x['still_thumbhash'])),
              ),
          ]
        : null,
  );
}

/// A file's intro and credits from its watch detail's segments; Silo's
/// recaps and previews have no place in the model.
List<Marker> segmentMarkers(List<Json> segments, int duration) => [
      for (final s in segments)
        if (s['kind'] == 'intro' || s['kind'] == 'credits')
          ?_marker(s['kind'] == 'intro' ? MarkerKind.intro : MarkerKind.credits, {'start': s['start_seconds'], 'end': s['end_seconds']}, duration),
    ];

/// Credits that end within five seconds of the end are the final credits.
Marker? _marker(MarkerKind kind, Object? m, int duration) {
  if (m is! Map) return null;
  final start = m['start'] as num?, end = m['end'] as num?;
  if (start == null || end == null || end <= start) return null;
  final endMs = (end * 1000).round();
  return Marker(kind, (start * 1000).round(), endMs, isFinal: kind == MarkerKind.credits && duration > 0 && endMs >= duration - 5000);
}

LazyCorners? _lazyCorners(Object? hash) => hash is String && hash.isNotEmpty ? LazyCorners(() => corners(hash)) : null;

Artwork _artwork(Json j) {
  final poster = art(j['poster_url'], j['poster_thumbhash']);
  final backdrop = art(j['backdrop_url'], j['backdrop_thumbhash']);
  final seriesPoster = art(j['series_poster_url'], j['series_poster_thumbhash']);
  final seriesBackdrop = art(j['series_backdrop_url'], j['series_backdrop_thumbhash']);
  final posterStill = j['poster_is_episode_still'] == true, backdropStill = j['backdrop_is_episode_still'] == true;
  if (j['type'] == 'episode') {
    // An episode's own image is its still, which Silo sends in either slot.
    final showBackdrop = seriesBackdrop ?? (backdropStill ? null : backdrop);
    return Artwork(
      image: backdropStill ? backdrop : (posterStill ? poster : null),
      showImage: seriesPoster ?? (posterStill ? null : poster),
      seasonImage: art(j['season_poster_url'], j['season_poster_thumbhash']),
      showBackdrop: showBackdrop,
      backdrop: showBackdrop,
      logo: art(j['logo_url']),
      lazyColors: _lazyCorners(j['series_backdrop_thumbhash'] ?? (backdropStill ? null : j['backdrop_thumbhash'])),
    );
  }
  final season = j['type'] == 'season';
  return Artwork(
    image: poster,
    backdrop: backdrop ?? seriesBackdrop,
    logo: art(j['logo_url']),
    showImage: season ? seriesPoster : null,
    showBackdrop: season ? seriesBackdrop : null,
    lazyColors: _lazyCorners(j['backdrop_thumbhash'] ?? j['series_backdrop_thumbhash']),
  );
}

/// A season from a show's season list.
Item season(Json s, Ref show, Artwork showArt) {
  final number = _int(s['season_number'])!;
  return Item(
    id: seasonId(show.id, number),
    kind: Kind.season,
    title: s['title'] as String? ?? '',
    show: show,
    number: number,
    summary: s['overview'] as String?,
    episodes: _rollup(s['user_data'] as Json?),
    count: _int(s['episode_count']),
    art: showArt.copyWith(image: art(s['poster_url'], s['poster_thumbhash']) ?? showArt.showImage),
  );
}

/// An episode from a season's episode list; [parent] is the season's item.
Item episode(Json e, Item parent) {
  final user = e['user_data'] as Json?;
  return Item(
    id: e['content_id'] as String,
    kind: Kind.episode,
    title: e['title'] as String? ?? '',
    show: parent.show,
    season: Ref(parent.id, title: parent.title, number: _int(e['season_number'])),
    number: _int(e['episode_number']),
    released: e['air_date'] as String?,
    summary: e['overview'] as String?,
    duration: _minutes(e['runtime']) ?? _ms(user?['duration_seconds']),
    position: user != null && user['played'] != true ? _ms(user['position_seconds']) : null,
    plays: user == null ? null : (user['played'] == true ? 1 : 0),
    art: Artwork(
      image: art(e['still_url'], e['still_thumbhash']),
      showImage: parent.art.showImage,
      seasonImage: parent.art.image,
      backdrop: parent.art.showBackdrop,
      showBackdrop: parent.art.showBackdrop,
      colors: parent.art.lazyColors == null ? parent.art.colors : null,
      lazyColors: parent.art.lazyColors,
    ),
  );
}

final _uhd = RegExp('4k|uhd', caseSensitive: false);
final _digits = RegExp(r'\d+');
final _layout = RegExp(r'^\d\.\d$');
final _atmos = RegExp('atmos', caseSensitive: false);
final _dtsx = RegExp('dts:x', caseSensitive: false);
final _ma = RegExp(r'\bMA\b');
final _hra = RegExp(r'\bHRA\b');

/// '2160p', '4K' or a height, as '4k', '1080', '720' or 'sd'.
String? _resolution(String? text, int height) {
  final h = _uhd.hasMatch(text ?? '') ? 2160 : int.tryParse(_digits.firstMatch(text ?? '')?[0] ?? '') ?? height;
  if (h >= 1500) return '4k';
  if (h >= 900) return '1080';
  if (h >= 650) return '720';
  return h != 0 ? 'sd' : null;
}

Range _range(Json v) {
  if (v['dolby_vision'] != null && v['dolby_vision'] != '' || (_int(v['dv_profile']) ?? 0) != 0) return Range.dv;
  if (v['hdr10_plus'] == true) return Range.hdr10plus;
  final type = '${v['video_range_type'] ?? ''} ${v['video_range'] ?? ''}'.toUpperCase();
  if (type.contains('HLG')) return Range.hlg;
  if (type.contains('HDR')) return Range.hdr10;
  return Range.sdr;
}

VideoStream _videoStream(Json v) {
  final range = _range(v);
  final dv = range == Range.dv;
  final profile = _int(v['dv_profile']);
  return VideoStream(
    range: range,
    codec: (v['codec'] as String?)?.toLowerCase(),
    dvProfile: dv && profile != 0 ? profile : null,
    dvCompat: dv ? _int(v['dv_bl_compat_id']) : null,
  );
}

/// FFmpeg's codec names, as the rest of the interface uses them.
const _codecs = {'subrip': 'srt', 'hdmv_pgs_subtitle': 'pgs', 'pgssub': 'pgs', 'dvdsub': 'vobsub', 'dts': 'dca'};
String? _codec(Object? c) => c is String && c.isNotEmpty ? _codecs[c.toLowerCase()] ?? c.toLowerCase() : null;

/// Audio tracks are numbered from 1 in the file's order, the ordinal Silo
/// plays them by plus one.
AudioStream _audioStream(Json s, int ordinal, int preferred) {
  final profile = s['profile'] as String? ?? '';
  final named = '$profile ${s['title'] ?? ''} ${s['embedded_title'] ?? ''}';
  final c = _codec(s['codec']);
  final layoutText = s['layout'] as String?;
  final layout = layoutText != null && _layout.hasMatch(layoutText) ? layoutText : channelLayout(_int(s['channels']));
  return AudioStream(
    id: ordinal + 1,
    index: ordinal,
    atmos: _atmos.hasMatch(named),
    dtsx: _dtsx.hasMatch(named),
    selected: ordinal == preferred,
    codec: c,
    channels: layout,
    dtsHd: c == 'dca' && _ma.hasMatch(profile) ? DtsHd.ma : (c == 'dca' && _hra.hasMatch(profile) ? DtsHd.hra : null),
    language: _language(s['language']),
    title: _text(s['embedded_title']) ?? _text(s['title']),
    format: c == null ? null : [c == 'dca' ? 'DTS' : c.toUpperCase(), ?layout].join(' '),
  );
}

/// Subtitles are numbered from 1 in Silo's combined order, files beside the
/// video first, then the file's own tracks. A file beside the video is named
/// by its place in that order, which a playback session turns into its URL.
SubtitleStream _subtitleStream(int place, Json s) {
  final external = s['external'] == true;
  return SubtitleStream(
    id: place + 1,
    forced: s['forced'] == true,
    hearingImpaired: s['hearing_impaired'] == true,
    selected: s['forced'] == true && s['default'] == true,
    index: external ? null : _int(s['index']),
    language: _language(s['language']),
    title: _text(s['embedded_title']) ?? _text(s['title']),
    codec: _codec(s['codec']),
    file: external ? 'subtitle:$place' : null,
  );
}

/// The place [_subtitleStream] gave a file beside the video, from its path.
int? subtitlePlace(String file) => file.startsWith('subtitle:') ? int.tryParse(file.substring('subtitle:'.length)) : null;

Version _fileVersion(Json f) {
  final video = jsonList(f['video_tracks']).firstOrNull;
  final audio = f['audio_tracks'] == null ? null : jsonList(f['audio_tracks']);
  final preferred = _int(f['effective_audio_track_index']) ?? (audio == null ? 0 : audio.indexWhere((a) => a['default'] == true).clamp(0, 1 << 30));
  // Silo counts files beside the video before the file's own tracks.
  final subs = jsonList(f['subtitle_tracks']);
  final ordered = [...subs.where((s) => s['external'] == true), ...subs.where((s) => s['external'] != true)];
  final fileId = f['file_id'] as String;
  return Version(
    id: fileId,
    thumbs: false,
    file: FileRef(fileId, '/api/v2/stream/$fileId'),
    container: _text(f['container'])?.split(',').first,
    bitrate: _int(f['bitrate']) == 0 ? null : _int(f['bitrate']),
    size: _int(f['file_size']) == 0 ? null : _int(f['file_size']),
    duration: _ms(f['duration']),
    videoCodec: _text(f['codec_video'])?.toLowerCase(),
    resolution: _resolution(f['resolution'] as String?, _int(video?['height']) ?? 0),
    video: video == null ? null : _videoStream(video),
    audio: audio == null ? null : [for (final (i, a) in audio.indexed) _audioStream(a, i, preferred)],
    subtitles: [for (final (i, s) in ordered.indexed) _subtitleStream(i, s)],
  );
}
