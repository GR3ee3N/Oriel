// Convert Tofa API replies into Oriel's server-neutral model.
//
// Tofa nests seasons and episodes inside `GET /api/v1/media/{show_id}` rather
// than giving them standalone detail endpoints. Synthetic ids carry the parent
// show id so item(), children(), setWatched() and playback queues can always
// resolve any season or episode back to its show:
//   season:  <showId>~s~<seasonUuid>
//   episode: <showId>~e~<episodeUuid>

import 'package:oriel_media/oriel_media.dart';

import 'api.dart' show art;

const ticksPerMs = 10000;

String? _text(Object? v) => v is String && v.isNotEmpty ? v : null;
String? _day(Object? v) => v is String && v.isNotEmpty ? (v.length > 10 ? v.substring(0, 10) : v) : null;
int? _minutes(Object? m) => m is num && m > 0 ? (m * 60000).round() : null;
int? _yearOf(Object? date, Object? explicitYear) {
  final y = jsonInt(explicitYear);
  if (y != null && y > 0) return y;
  final d = _day(date);
  return d != null && d.length >= 4 ? int.tryParse(d.substring(0, 4)) : null;
}

/// The ids of the files belonging to [titles], which are episodes or a movie.
List<String> fileIds(Iterable<Json> titles, {bool availableOnly = false}) => [
      for (final title in titles)
        for (final f in jsonList(title['files']))
          if (f['id'] case final String id when !availableOnly || f['available'] != false) id,
    ];

/// Canonical Watchlist GUID for a TMDB-matched title.
String? tmdbGuid(Object? mediaType, Object? tmdbId) {
  final id = jsonInt(tmdbId);
  if (id == null || id <= 0) return null;
  final kind = switch (mediaType) {
    'tv' || 'series' || 'show' => 'tv',
    'movie' => 'movie',
    _ => null,
  };
  return kind == null ? null : 'tmdb://$kind/$id';
}

/// Parse a `tmdb://<movie|tv>/<id>` GUID.
({String mediaType, int tmdbId})? parseTmdbGuid(String? guid) {
  if (guid == null || !guid.startsWith('tmdb://')) return null;
  final parts = guid.substring('tmdb://'.length).split('/');
  if (parts.length != 2) return null;
  final id = int.tryParse(parts[1]);
  if (id == null || id <= 0 || (parts[0] != 'movie' && parts[0] != 'tv')) return null;
  return (mediaType: parts[0], tmdbId: id);
}

/// Synthetic season id carrying both the show id and Tofa's season UUID.
String seasonId(String showId, String seasonUuid) => '$showId~s~$seasonUuid';

/// Synthetic episode id carrying both the show id and Tofa's episode UUID.
String episodeId(String showId, String episodeUuid) => '$showId~e~$episodeUuid';

({String showId, String seasonUuid})? seasonOf(String id) {
  final at = id.indexOf('~s~');
  return at > 0 && at + 3 < id.length ? (showId: id.substring(0, at), seasonUuid: id.substring(at + 3)) : null;
}

({String showId, String episodeUuid})? episodeOf(String id) {
  final at = id.indexOf('~e~');
  return at > 0 && at + 3 < id.length ? (showId: id.substring(0, at), episodeUuid: id.substring(at + 3)) : null;
}

Kind _kindOf(Object? mediaType) => switch (mediaType) {
      'movie' => Kind.movie,
      'tv' || 'series' => Kind.show,
      'season' => Kind.season,
      'episode' => Kind.episode,
      'collection' => Kind.collection,
      _ => Kind.other,
    };

/// A title's IMDb score, and Tofa's audience score out of 100, which its rating
/// sort goes by. `rating` is an open-ended popularity figure, such as 148.2.
List<Rating> _ratingsOf(Json j) {
  final imdb = (j['imdb_rating'] as num?)?.toDouble();
  final audience = (j['tofa_audience_rating'] as num?)?.toDouble();
  return [
    if (imdb != null && imdb > 0) Rating((imdb * 10).round() / 10, source: RatingSource.imdb, percent: false),
    if (audience != null && audience > 0) Rating(audience / 10, source: RatingSource.star, percent: true),
  ];
}

String? _resolutionOf(int? width, int? height, Object? label) {
  if (label is String && label.isNotEmpty) {
    final l = label.toLowerCase();
    if (l.contains('4k') || l.contains('2160')) return '4k';
    if (l.contains('1080')) return '1080';
    if (l.contains('720')) return '720';
    if (l.contains('480') || l.contains('sd')) return 'sd';
  }
  final h = height ?? 0;
  final w = width ?? 0;
  if (h >= 1600 || w >= 3200) return '4k';
  if (h >= 800 || w >= 1600) return '1080';
  if (h >= 600 || w >= 1100) return '720';
  if (h > 0 || w > 0) return 'sd';
  return null;
}

Range _rangeOf(Object? dynamicRange, Object? videoRange, Object? hdr, Object? dvProfile) {
  if (jsonInt(dvProfile) != null) return Range.dv;
  final raw = (dynamicRange ?? videoRange) as String?;
  if (raw != null) {
    final l = raw.toLowerCase();
    if (l.contains('dolby') || l == 'dv' || l == 'dovi') return Range.dv;
    if (l.contains('10_plus') || l.contains('10+')) return Range.hdr10plus;
    if (l.contains('hlg')) return Range.hlg;
    if (l.contains('hdr')) return Range.hdr10;
  }
  return hdr == true ? Range.hdr10 : Range.sdr;
}

Sound? _soundFromFormat(Json? fmt) {
  if (fmt == null) return null;
  final kind = fmt['format'] as String? ?? '';
  final carrier = normalizeCodec(fmt['carrier']);
  final channels = _text(fmt['channels_label']);
  final codec = switch (kind) {
    'atmos' => carrier ?? 'truehd',
    'true_hd' => 'truehd',
    'dd_plus' => 'eac3',
    'dd' => 'ac3',
    'dts_x' || 'dts_hd_ma' || 'dts_hd_hra' || 'dts' || 'dts_es' => 'dca',
    'aac' || 'flac' || 'opus' || 'mp3' || 'vorbis' || 'pcm' || 'alac' => kind,
    _ => carrier,
  };
  return Sound(
    codec: codec,
    channels: channels,
    atmos: kind == 'atmos',
    dtsx: kind == 'dts_x',
    dtsHd: kind == 'dts_hd_ma' ? DtsHd.ma : (kind == 'dts_hd_hra' ? DtsHd.hra : null),
  );
}

AudioStream _audioStream(Json t, Map<int, Json> formatByIndex, bool isFirst) {
  final index = jsonInt(t['index']) ?? 0;
  final fmt = formatByIndex[index];
  final fmtKind = fmt?['format'] as String? ?? '';
  final codec = normalizeCodec(t['codec']) ?? normalizeCodec(fmt?['carrier']);
  final profile = _text(t['profile']) ?? '';
  final title = _text(t['title']);
  final checkText = '$profile ${title ?? ''} ${fmt?['label'] ?? ''}';
  final atmos = t['atmos'] == true || fmtKind == 'atmos' || isAtmos(checkText);
  final dtsx = fmtKind == 'dts_x' || isDtsX(checkText);
  final dtsHd = fmtKind == 'dts_hd_ma'
      ? DtsHd.ma
      : (fmtKind == 'dts_hd_hra' ? DtsHd.hra : dtsHdOf(codec, checkText));
  return AudioStream(
    id: index + 1,
    index: index,
    selected: isFirst,
    codec: codec,
    channels: _text(fmt?['channels_label']) ?? channelLayout(jsonInt(t['channels'])),
    atmos: atmos,
    dtsx: dtsx,
    dtsHd: dtsHd,
    language: cleanLanguageTag(t['language']),
    title: title,
    format: _text(fmt?['short_label']) ?? _text(fmt?['label']),
  );
}

SubtitleStream _subtitleStream(String fileId, Json t) {
  final index = jsonInt(t['index']) ?? 0;
  final role = t['role'] as String?;
  final external = t['external'] == true;
  return SubtitleStream(
    id: index + 1,
    index: index,
    selected: false,
    codec: normalizeCodec(t['codec']),
    language: cleanLanguageTag(t['language']),
    title: _text(t['title']),
    forced: t['forced'] == true || role == 'forced',
    hearingImpaired: t['sdh'] == true,
    file: external ? '/api/v1/stream/$fileId/subtitles/$index' : null,
  );
}

// On a title with several files, a missing progress row means start that file at zero.
List<Version> _versions(List<Json> files, Map<String, Json> progressByFile, {bool thumbs = false}) => [
      for (final f in files)
        if (f['available'] != false)
          fileVersion(f, thumbs: thumbs, progress: progressByFile[f['id']] ?? (files.length > 1 ? const {} : null)),
    ];

/// Convert one `MediaFile` into a model [Version].
Version fileVersion(Json f, {bool thumbs = false, Json? progress}) {
  final id = f['id'] as String;
  final format = f['format'] as Json?;
  final videoFmt = format?['video'] as Json?;
  final audioFmt = format?['audio'] as Json?;
  final audioFmts = {
    for (final af in jsonList(format?['audio_tracks']))
      if (jsonInt(af['track_index']) case final idx?) idx: af,
  };
  final rawAudio = jsonList(f['audio_tracks']);
  final rawSubs = jsonList(f['subtitle_tracks']);
  final dvProfile = jsonInt(f['dolby_vision_profile']);
  final dvCompat = jsonInt(f['dolby_vision_bl_compat_id']);
  final videoCodec = normalizeCodec(f['video_codec']);
  final bitrate = jsonInt(f['bitrate']);
  final completed = progress?['completed'] == true;
  final position = jsonInt(progress?['position_ms']) ?? 0;
  return Version(
    id: id,
    container: _text(f['container'])?.toLowerCase(),
    // Tofa probes bitrate in bits/sec; Oriel's Version.bitrate is kbps.
    bitrate: bitrate != null && bitrate > 0 ? (bitrate > 200000 ? (bitrate / 1000).round() : bitrate) : null,
    resolution: _resolutionOf(jsonInt(f['active_width']), jsonInt(f['active_height']), f['resolution'] ?? format?['resolution_label']),
    videoCodec: videoCodec,
    size: jsonInt(f['file_size']),
    duration: jsonInt(f['duration_ms']),
    progress: progress == null ? null : (position: !completed && position > 0 ? position : null, plays: completed ? 1 : 0),
    thumbs: thumbs,
    file: FileRef(id, '/api/v1/stream/$id/direct'),
    sound: _soundFromFormat(audioFmt) ??
        (rawAudio.isNotEmpty
            ? _audioStream(rawAudio.first, audioFmts, true)
            : (f['audio_codec'] != null ? Sound(codec: normalizeCodec(f['audio_codec'])) : null)),
    video: VideoStream(
      codec: videoCodec,
      range: _rangeOf(videoFmt?['dynamic_range'], f['video_range'], f['hdr'], dvProfile),
      dvProfile: dvProfile,
      dvCompat: dvCompat,
    ),
    audio: rawAudio.isEmpty ? null : [for (var i = 0; i < rawAudio.length; i++) _audioStream(rawAudio[i], audioFmts, i == 0)],
    subtitles: rawSubs.isEmpty ? null : [for (final s in rawSubs) _subtitleStream(id, s)],
  );
}

/// Convert a `MediaSummary` or `MediaDetail` into an [Item].
Item item(Json j, {String? library, Map<String, Json> progressByFile = const {}}) {
  final kind = _kindOf(j['media_type']);
  final detail = j.containsKey('files');
  final files = detail ? jsonList(j['files']) : const <Json>[];
  final versions = _versions(files, progressByFile);
  final fileProgress = versions.firstOrNull?.progress;
  final watchMark = j['watch_mark'] as Json?;
  final markState = watchMark?['state'] as String?;

  int? plays;
  if (fileProgress != null) {
    plays = fileProgress.plays;
  } else if (j['watched'] is bool) {
    plays = j['watched'] == true ? 1 : 0;
  } else if (markState == 'watched') {
    plays = 1;
  }

  int? position = fileProgress?.position;
  final duration = versions.firstOrNull?.duration ?? _minutes(j['runtime_minutes']);
  if (fileProgress == null && duration != null && watchMark?['progress_percent'] is num) {
    final pct = (watchMark!['progress_percent'] as num).toDouble();
    if (pct > 0 && pct < 100) position = (duration * pct / 100).round();
  }

  Episodes? episodes;
  if (kind == Kind.show) {
    final rawSeasons = jsonList(j['seasons']);
    if (rawSeasons.isNotEmpty) {
      var total = 0, watched = 0;
      for (final s in rawSeasons) {
        if ((jsonInt(s['season_number']) ?? 0) == 0) continue;
        for (final ep in jsonList(s['episodes'])) {
          final epFiles = jsonList(ep['files']);
          if (epFiles.isEmpty) continue;
          total++;
          if (epFiles.any((f) => progressByFile[f['id']]?['completed'] == true)) watched++;
        }
      }
      if (total > 0) episodes = Episodes(total, watched);
    } else if (jsonInt(j['unwatched_episode_count']) case final left?) {
      episodes = Episodes(left, 0);
    } else if (jsonInt(watchMark?['episodes_left']) case final left?) {
      episodes = Episodes(left, 0);
    }
  }

  final genres = [for (final g in (j['genres'] as List? ?? const [])) if (g is String && g.isNotEmpty) g];
  final directors = detail
      ? [for (final c in jsonList(j['crew'])) if (c['job'] == 'Director' && c['name'] is String) c['name'] as String]
      : null;
  final cast = detail
      ? [
          for (final c in jsonList(j['cast']))
            Person(
              // Media query filters cast by person name (`?cast=Name`).
              id: _text(c['name']),
              name: c['name'] as String? ?? '',
              role: _text(c['role']),
              photo: art(c['profile_url']),
            ),
        ]
      : null;

  final fmt = j['format'] as Json?;
  final summaryVersions = !detail && fmt != null
      ? [
          Version(
            id: '',
            thumbs: false,
            resolution: _resolutionOf(null, null, fmt['resolution_label'] ?? (fmt['is_4k'] == true ? '4k' : null)),
            sound: _soundFromFormat(fmt['audio'] as Json?),
            video: fmt['video'] is Map
                ? VideoStream(range: _rangeOf((fmt['video'] as Map)['dynamic_range'], null, null, null))
                : null,
          ),
        ]
      : null;

  final tmdbId = jsonInt(j['tmdb_id']) ??
      () {
        for (final p in jsonList(j['provider_ids'])) {
          if (p['provider'] == 'tmdb') return jsonInt(p['provider_id']);
        }
        return null;
      }();

  final seasonList = detail && kind == Kind.show ? jsonList(j['seasons']) : const <Json>[];
  return Item(
    id: j['id'] as String,
    kind: kind,
    title: j['title'] as String? ?? '',
    art: Artwork(
      image: art(j['poster_path']),
      backdrop: art(j['backdrop_path']),
      logo: art(j['logo_path']),
    ),
    year: _yearOf(j['release_date'], j['year']),
    released: _day(j['release_date']),
    summary: _text(j['overview']),
    tagline: detail ? _text(j['tagline']) : null,
    studio: (j['studios'] as List?)?.whereType<String>().firstOrNull,
    ageRating: parseAgeRating(_text(j['content_rating'])),
    ratings: _ratingsOf(j),
    duration: duration,
    position: position != null && position > 0 ? position : null,
    plays: plays,
    episodes: episodes,
    count: seasonList.isNotEmpty ? seasonList.where((s) => (jsonInt(s['season_number']) ?? 0) > 0).length : null,
    library: _text(j['library_id']) ?? library,
    genres: genres.isEmpty ? null : genres,
    directors: directors != null && directors.isEmpty ? null : directors,
    cast: cast != null && cast.isEmpty ? null : cast,
    guid: tmdbGuid(j['media_type'], tmdbId),
    versions: versions.isNotEmpty ? versions : summaryVersions,
  );
}

/// Convert a `ContinueWatchingItem` from `GET /api/v1/users/me/continue`.
Item continueItem(Json j) {
  final isEpisode = j['episode_id'] != null;
  final showId = j['media_id'] as String;
  final sUuid = j['season_id'] as String?;
  final eUuid = j['episode_id'] as String?;
  final duration = jsonInt(j['duration_ms']) ?? _minutes(j['runtime_minutes']);
  final pos = jsonInt(j['position_ms']);
  final genres = [for (final g in (j['genres'] as List? ?? const [])) if (g is String && g.isNotEmpty) g];
  if (isEpisode && eUuid != null) {
    return Item(
      id: episodeId(showId, eUuid),
      kind: Kind.episode,
      title: _text(j['episode_title']) ?? 'Episode ${jsonInt(j['episode_number']) ?? ''}',
      show: Ref(showId, title: _text(j['title'])),
      season: sUuid != null ? Ref(seasonId(showId, sUuid), number: jsonInt(j['season_number'])) : null,
      number: jsonInt(j['episode_number']),
      year: _yearOf(j['air_date'], j['year']),
      released: _day(j['air_date']),
      summary: _text(j['overview']) ?? _text(j['series_overview']),
      ageRating: parseAgeRating(_text(j['content_rating'])),
      // The scores here are the show's; Tofa has none for episodes.
      duration: duration,
      position: pos != null && pos > 0 ? pos : null,
      plays: 0,
      genres: genres.isEmpty ? null : genres,
      art: Artwork(
        image: art(j['backdrop_path']),
        backdrop: art(j['backdrop_path']),
        showBackdrop: art(j['backdrop_path']),
        showImage: art(j['poster_path']),
        logo: art(j['logo_path']),
      ),
    );
  }
  return Item(
    id: showId,
    kind: _kindOf(j['media_type'] ?? 'movie'),
    title: j['title'] as String? ?? '',
    year: _yearOf(j['air_date'], j['year']),
    released: _day(j['air_date']),
    summary: _text(j['overview']),
    ageRating: parseAgeRating(_text(j['content_rating'])),
    ratings: _ratingsOf(j),
    duration: duration,
    position: pos != null && pos > 0 ? pos : null,
    plays: 0,
    genres: genres.isEmpty ? null : genres,
    art: Artwork(
      image: art(j['poster_path']),
      backdrop: art(j['backdrop_path']),
      logo: art(j['logo_path']),
    ),
  );
}

/// Seasons of a show from `MediaDetail`.
List<Item> seasonsOf(Json showDetail, Map<String, Json> progressByFile) {
  final showId = showDetail['id'] as String;
  final showTitle = showDetail['title'] as String? ?? '';
  final showYear = _yearOf(showDetail['release_date'], showDetail['year']);
  final showArt = Artwork(
    image: art(showDetail['poster_path']),
    backdrop: art(showDetail['backdrop_path']),
    logo: art(showDetail['logo_path']),
    showImage: art(showDetail['poster_path']),
    showBackdrop: art(showDetail['backdrop_path']),
  );
  final list = jsonList(showDetail['seasons'])
    ..sort((a, b) => (jsonInt(a['season_number']) ?? 0).compareTo(jsonInt(b['season_number']) ?? 0));
  return [
    for (final s in list)
      () {
        final sUuid = s['id'] as String;
        final number = jsonInt(s['season_number']) ?? 0;
        final eps = jsonList(s['episodes']);
        var total = 0, watched = 0;
        for (final ep in eps) {
          final files = jsonList(ep['files']);
          if (files.isEmpty) continue;
          total++;
          if (files.any((f) => progressByFile[f['id']]?['completed'] == true)) watched++;
        }
        return Item(
          id: seasonId(showId, sUuid),
          kind: Kind.season,
          title: _text(s['title']) ?? (number == 0 ? 'Specials' : 'Season $number'),
          show: Ref(showId, title: showTitle),
          number: number,
          year: _yearOf(s['air_date'], null),
          showYear: showYear,
          released: _day(s['air_date']),
          summary: _text(s['overview']),
          episodes: total > 0 ? Episodes(total, watched) : null,
          count: jsonInt(s['episode_count']) ?? total,
          library: _text(showDetail['library_id']),
          art: showArt.copyWith(image: art(s['poster_path']) ?? showArt.showImage),
        );
      }(),
  ];
}

/// Episodes of one season from `MediaDetail`.
List<Item> episodesOf(Json showDetail, Json seasonJson, Map<String, Json> progressByFile) {
  final showId = showDetail['id'] as String;
  final showTitle = showDetail['title'] as String? ?? '';
  final sUuid = seasonJson['id'] as String;
  final sNumber = jsonInt(seasonJson['season_number']) ?? 0;
  final sTitle = _text(seasonJson['title']) ?? (sNumber == 0 ? 'Specials' : 'Season $sNumber');
  final showPoster = art(showDetail['poster_path']);
  final showBackdrop = art(showDetail['backdrop_path']);
  final seasonPoster = art(seasonJson['poster_path']);
  final list = jsonList(seasonJson['episodes'])
    ..sort((a, b) => (jsonInt(a['episode_number']) ?? 0).compareTo(jsonInt(b['episode_number']) ?? 0));
  return [
    for (final ep in list)
      () {
        final eUuid = ep['id'] as String;
        final quickviewReady = ep['quickview_ready'] == true;
        final versions = _versions(jsonList(ep['files']), progressByFile, thumbs: quickviewReady);
        final progress = versions.firstOrNull?.progress;
        return Item(
          id: episodeId(showId, eUuid),
          kind: Kind.episode,
          title: _text(ep['title']) ?? 'Episode ${jsonInt(ep['episode_number']) ?? ''}',
          show: Ref(showId, title: showTitle),
          season: Ref(seasonId(showId, sUuid), title: sTitle, number: sNumber),
          number: jsonInt(ep['episode_number']),
          released: _day(ep['air_date']),
          summary: _text(ep['overview']),
          duration: versions.firstOrNull?.duration ?? _minutes(ep['runtime_minutes']),
          position: progress?.position,
          plays: progress?.plays ?? 0,
          library: _text(showDetail['library_id']),
          versions: versions.isEmpty ? null : versions,
          art: Artwork(
            image: art(ep['still_path']),
            backdrop: showBackdrop,
            showBackdrop: showBackdrop,
            showImage: showPoster,
            seasonImage: seasonPoster,
            logo: art(showDetail['logo_path']),
          ),
        );
      }(),
  ];
}

/// Convert a `CollectionSummary` or `SearchCollection` into a [Kind.collection] [Item].
Item collectionSummary(Json c) => Item(
      id: c['id'] as String,
      kind: Kind.collection,
      title: c['name'] as String? ?? '',
      count: jsonInt(c['item_count']) ?? jsonInt(c['total_count']),
      art: Artwork(
        image: art(c['poster_url'] ?? c['poster_path']),
        backdrop: art(c['backdrop_url'] ?? c['backdrop_path']),
        logo: art(c['logo_url']),
      ),
    );

/// Convert a `WatchlistItem` from `GET /api/v1/users/me/watchlist`.
Item watchlistItem(Json w) {
  final mediaType = w['media_type'] as String? ?? 'movie';
  final guid = tmdbGuid(mediaType, w['tmdb_id']);
  final genres = [for (final g in (w['genres'] as List? ?? const [])) if (g is String && g.isNotEmpty) g];
  return Item(
    id: _text(w['media_id']) ?? guid ?? (w['title'] as String? ?? ''),
    kind: _kindOf(mediaType),
    title: w['title'] as String? ?? '',
    year: jsonInt(w['year']),
    summary: _text(w['overview']),
    ageRating: parseAgeRating(_text(w['content_rating'])),
    ratings: _ratingsOf(w),
    duration: _minutes(w['runtime_minutes']),
    genres: genres.isEmpty ? null : genres,
    guid: guid,
    art: Artwork(
      image: art(w['poster_path']),
      backdrop: art(w['backdrop_path']),
      logo: art(w['logo_path']),
    ),
  );
}

/// Convert an `AnnotatedDiscoveryItem` (from collections or person filmography) when owned locally.
Item? ownedDiscoveryItem(Json d) {
  final id = _text(d['local_media_id']);
  if (id == null) return null;
  final mediaType = d['media_type'] as String? ?? 'movie';
  return Item(
    id: id,
    kind: _kindOf(mediaType),
    title: d['title'] as String? ?? d['name'] as String? ?? '',
    year: _yearOf(d['release_date'] ?? d['first_air_date'], d['year']),
    released: _day(d['release_date'] ?? d['first_air_date']),
    summary: _text(d['overview']),
    ratings: _ratingsOf(d),
    guid: tmdbGuid(mediaType, d['tmdb_id'] ?? d['id']),
    art: Artwork(
      image: art(d['poster_path'] ?? d['poster_url']),
      backdrop: art(d['backdrop_path'] ?? d['backdrop_url']),
      logo: art(d['logo_path'] ?? d['logo_url']),
    ),
  );
}

/// Convert a `DetailResponse` from `GET /api/v1/discovery/detail/{media_type}/{tmdb_id}`.
Item discoveryDetailItem(String guid, String mediaType, Json d) {
  final genres = [
    for (final g in (d['genres'] as List? ?? const []))
      if (g is String) g else if (g is Map && g['name'] is String) g['name'] as String,
  ];
  return Item(
    id: _text(d['local_media_id']) ?? guid,
    kind: _kindOf(mediaType),
    title: d['title'] as String? ?? d['name'] as String? ?? '',
    year: _yearOf(d['release_date'] ?? d['first_air_date'], d['year']),
    released: _day(d['release_date'] ?? d['first_air_date']),
    summary: _text(d['overview']),
    tagline: _text(d['tagline']),
    ageRating: parseAgeRating(_text(d['content_rating'])),
    ratings: _ratingsOf(d),
    duration: _minutes(d['runtime'] ?? d['runtime_minutes']),
    genres: genres.isEmpty ? null : genres,
    guid: guid,
    art: Artwork(
      image: art(d['poster_path'] ?? d['poster_url']),
      backdrop: art(d['backdrop_path'] ?? d['backdrop_url']),
      logo: art(d['logo_path'] ?? d['logo_url']),
    ),
  );
}

/// Convert QuickView `segments` into Oriel [Marker]s (intro and credits).
List<Marker> quickviewMarkers(List<Json> segments, int durationMs) {
  final out = <Marker>[];
  for (final s in segments) {
    final type = (s['segment_type'] as String? ?? '').toLowerCase();
    final kind = switch (type) {
      'intro' || 'opening' => MarkerKind.intro,
      'outro' || 'credits' || 'ending' => MarkerKind.credits,
      _ => null,
    };
    if (kind == null) continue;
    final startTicks = jsonInt(s['start_ticks']);
    final endTicks = jsonInt(s['end_ticks']);
    if (startTicks == null || endTicks == null || endTicks <= startTicks) continue;
    final startMs = (startTicks / ticksPerMs).round();
    final endMs = (endTicks / ticksPerMs).round();
    final isFinal = kind == MarkerKind.credits && (s['runs_to_end'] == true || (durationMs > 0 && endMs >= durationMs - 5000));
    out.add(Marker(kind, startMs, endMs, isFinal: isFinal));
  }
  return out;
}

/// Convert QuickView `chapters` into Oriel [Chapter]s.
List<Chapter> quickviewChapters(String fileId, List<Json> chapters) {
  final out = <Chapter>[];
  for (var i = 0; i < chapters.length; i++) {
    final c = chapters[i];
    final startTicks = jsonInt(c['start_ticks']);
    if (startTicks == null) continue;
    final idx = jsonInt(c['chapter_index']) ?? i;
    final hasImage = _text(c['image_rel_path']) != null || _text(c['image_tag']) != null;
    final nextTicks = i + 1 < chapters.length ? jsonInt(chapters[i + 1]['start_ticks']) : null;
    out.add(Chapter(
      title: _text(c['title']),
      start: (startTicks / ticksPerMs).round(),
      end: nextTicks != null && nextTicks > startTicks ? (nextTicks / ticksPerMs).round() : null,
      image: hasImage ? ArtRef('/api/v1/media/$fileId/quickview/chapters/$idx') : null,
      version: fileId,
    ));
  }
  return out;
}
