// Playback against a Tofa media server: client-side play queues, stream
// negotiation via GET /api/v1/stream/{file_id}/info, progress reports in
// 100-ns ticks, session teardown and QuickView v2 sprite-sheet scrub previews.

import 'dart:async';
import 'dart:math';

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'api.dart' as api;
import 'client.dart';
import 'convert.dart' as convert;

const _directVideo = ['hevc', 'h264', 'vp9', 'av1', 'mpeg2video', 'vc1'];
const _transcodeVideo = ['hevc', 'h264'];
const _directAudio = 'truehd,dts,dtshd,eac3,ac3,aac,flac,pcm,opus,mp3,mp2';
const _directContainers = 'mkv,mp4,m2ts,ts,avi,mov,webm';

class _ActiveStream {
  _ActiveStream(this.sid, this.token, this.lastPositionMs);
  final String sid;
  final String token;
  int lastPositionMs;
}

class TofaPlayback implements PlaybackBackend {
  TofaPlayback(this.server, {TrackChoices? choices}) : choices = choices ?? TrackChoices();

  final Server server;
  final TrackChoices choices;
  final _queues = LocalQueue<Item>();
  final _active = <String, _ActiveStream>{};
  final _requests = StreamRequests();
  final _retiring = <String, _ActiveStream>{};
  Timer? _retireTimer;

  Future<List<Item>> _showEpisodes(String showId) async {
    final detail = (await api.get(server, '/media/$showId', {'local_images': true})) as Json;
    final seasons = jsonList(detail['seasons']);
    final numbered = seasons.where((s) => (jsonInt(s['season_number']) ?? 0) > 0).toList()
      ..sort((a, b) => (jsonInt(a['season_number']) ?? 0).compareTo(jsonInt(b['season_number']) ?? 0));
    final ordered = [
      ...numbered,
      ...seasons.where((s) => (jsonInt(s['season_number']) ?? 0) == 0),
    ];
    final fileIds = convert.fileIds([for (final s in ordered) ...jsonList(s['episodes'])], availableOnly: true);
    final progress = await api.progress(server, fileIds);
    return [
      for (final s in ordered)
        for (final episode in convert.episodesOf(detail, s, progress))
          if (episode.versions?.isNotEmpty == true) episode,
    ];
  }

  Future<List<Item>> _collectionItems(String collectionId) async {
    final c = (await api.get(server, '/collections/$collectionId')) as Map;
    final out = <Item>[];
    for (final raw in jsonList(c['items'])) {
      final mapped = convert.ownedDiscoveryItem(raw);
      if (mapped != null) out.add(mapped);
    }
    return out;
  }

  Future<List<Item>> _loadOrder(String kind, String ref) async => switch (kind) {
        'item' => [convert.item((await api.get(server, '/media/$ref', {'local_images': true})) as Json)],
        'show' => await _showEpisodes(ref),
        'collection' => await _collectionItems(ref),
        _ => throw StateError('unknown play queue $kind:$ref'),
      };

  Queue _windowOf(String id, QueueOrder<Item> order, int at) {
    final (:start, :slice) = _queues.slice(order, at);
    return Queue(
      id: id,
      total: order.entries.length,
      shuffled: order.shuffled,
      start: start,
      entries: [for (final (i, it) in slice.indexed) QueueEntry('${start + i}', it)],
    );
  }

  @override
  Future<({Queue queue, QueueEntry first})> queue(QueueSource source) async {
    String id;
    var first = 0;
    switch (source) {
      case ItemSource(item: final ref):
        final ep = convert.episodeOf(ref);
        if (ep != null) {
          id = 'show:${ep.showId}';
          final o = await _queues.order(id, _loadOrder);
          first = o.entries.indexWhere((i) => i.id == ref);
          if (first < 0) throw StateError('$ref is unavailable');
        } else {
          id = 'item:$ref';
        }
      case CollectionSource(:final collection, shuffle: final mixed):
        id = mixed ? await _queues.shuffled('collection:$collection', _loadOrder) : 'collection:$collection';
      case PlaylistSource():
        throw StateError('Tofa has no playlists');
    }
    final o = await _queues.order(id, _loadOrder);
    if (o.entries.isEmpty) throw StateError('the play queue is empty');
    final q = _windowOf(id, o, first);
    return (queue: q, first: q.entries.where((e) => e.entry == '$first').firstOrNull ?? q.entries.first);
  }

  @override
  Future<Queue> around(String queue, [String? entry]) async =>
      _windowOf(queue, await _queues.order(queue, _loadOrder), entry == null ? 0 : (int.tryParse(entry) ?? 0));

  String _fileOf(Item item, int version) {
    final versions = item.versions ?? const [];
    final file = version < versions.length ? versions[version].file : null;
    if (file == null) throw StateError('${item.id} has no version $version');
    return file.id;
  }

  Future<void> _teardown(_ActiveStream active) async {
    try {
      await server.send('POST', '/stream/s/${active.sid}/stopped', params: {'st': active.token});
    } catch (e) {
      debug('tofa: stop stream beacon: $e');
    }
    try {
      await server.send('DELETE', '/stream/s/${active.sid}', params: {'st': active.token});
    } catch (e) {
      debug('tofa: delete stream session: $e');
    }
  }

  /// Defer session teardown so Kodi can finish closing the old HTTP/HLS stream
  /// cleanly before Tofa starts returning 410 Gone for its segments.
  void _retire(_ActiveStream active, {Duration delay = const Duration(seconds: 3)}) {
    if (_active.values.any((s) => s.sid == active.sid)) return;
    _retiring[active.sid] = active;
    _retireTimer?.cancel();
    _retireTimer = Timer(delay, () {
      _flushRetiring();
    });
  }

  Future<void> _flushRetiring() async {
    _retireTimer?.cancel();
    _retireTimer = null;
    if (_retiring.isEmpty) return;
    final list = _retiring.values.toList();
    _retiring.clear();
    await [for (final s in list) _teardown(s)].wait;
  }

  Future<void> _finalProgress(_ActiveStream active) async {
    try {
      await server.send(
        'POST',
        '/stream/s/${active.sid}/progress',
        params: {'st': active.token},
        body: {'position_ticks': active.lastPositionMs * convert.ticksPerMs, 'is_paused': false, 'ended': true},
      );
    } catch (e) {
      debug('tofa: final progress: $e');
    }
  }

  @override
  Future<MediaStream> stream({
    required Item item,
    required int version,
    required String session,
    required int at,
    required bool direct,
    required Quality quality,
    List<String>? decoders,
    required int audio,
    required int subtitle,
  }) async {
    final fileId = _fileOf(item, version);
    final videoCodecs = decoders != null ? _directVideo.where((c) => !hardwareCodecs.contains(c) || decoders.contains(c)).toList() : _directVideo;
    final transcodeCodecs = decoders != null ? _transcodeVideo.where(decoders.contains).toList() : _transcodeVideo;
    final params = <String, Object?>{
      'direct_play_video_codecs': videoCodecs.join(','),
      'direct_play_audio_codecs': _directAudio,
      'direct_play_containers': _directContainers,
      'transcode_video_codecs': (transcodeCodecs.isEmpty ? ['h264'] : transcodeCodecs).join(','),
      'hdr_supported': true,
      'h264_10bit_supported': true,
      'hevc_10bit_supported': true,
      'deinterlacing_supported': true,
      'client_render_bitmap_subtitles': true,
      'client_render_vobsub_subtitles': true,
      'client_render_embedded_vobsub_subtitles': true,
      'include_text_subtitles': true,
      'subtitle_contract_version': 2,
      'dry_run': false,
      // Always send resume_ticks (even 0) so the server does not substitute a saved position.
      'resume_ticks': at * convert.ticksPerMs,
      if (direct) 'quality_mode': 'original',
      if (!direct && quality.kbps != original) 'max_bitrate': quality.kbps,
      if (!direct) 'force_method': 'Transcode',
      if (audio != 0) 'audio_stream_index': audio - 1,
    };

    // Match selected subtitle track for transcodes.
    final v = item.versions != null && version < item.versions!.length ? item.versions![version] : null;
    final selectedSub = subtitle != 0 ? v?.subtitles?.where((s) => s.id == subtitle).firstOrNull : null;
    if (!direct && selectedSub != null) {
      final subIdx = selectedSub.index ?? (subtitle - 1);
      final isBitmap = selectedSub.codec == 'pgs' || selectedSub.codec == 'vobsub' || selectedSub.codec == 'dvb';
      if (isBitmap) params['burn_subtitle_index'] = subIdx;
    }

    final (:value, :latest) = await _requests.resolve(session, server.get('/stream/$fileId/info', params));
    final info = value as Map;
    final streamUrl = info['stream_url'] as String? ?? '';
    final sid = info['session_id'] as String? ?? '';
    final st = info['session_token'] as String? ?? '';
    if (streamUrl.isEmpty || sid.isEmpty) throw Exception('The server returned no playable stream');

    final playMethod = info['play_method'] as String? ?? '';
    final generation = info['generation'] as Map?;
    final clockBasis = generation?['player_clock_basis'] as String?;
    final startTicks = jsonInt(generation?['stream_start_content_ticks']) ?? jsonInt(info['start_position_ticks']);
    final rawOffsetMs = (clockBasis == 'stream_local' || (!direct && playMethod != 'DirectPlay')) && startTicks != null
        ? (startTicks / convert.ticksPerMs).round()
        : null;
    // Clamp so rounding never places the stream offset past the floored start second.
    final offsetMs = rawOffsetMs != null ? min(rawOffsetMs, (at ~/ 1000) * 1000) : null;

    final burnList = jsonList(info['burn_in_subtitle_tracks']);
    final selectedIdx = selectedSub?.index ?? (subtitle > 0 ? subtitle - 1 : null);
    final burnt = !direct && selectedIdx != null && (params.containsKey('burn_subtitle_index') || burnList.any((s) => jsonInt(s['index']) == selectedIdx));

    String? subtitleFile;
    if (!direct && !burnt && selectedIdx != null) {
      final subTracks = jsonList(info['subtitle_tracks']);
      final match = subTracks.where((s) => jsonInt(s['index']) == selectedIdx).firstOrNull;
      final codec = normalizeCodec(match?['codec']) ?? selectedSub?.codec;
      final ext = codec == 'ass' || codec == 'ssa' ? 'full.ass' : 'full.vtt';
      subtitleFile = '/api/v1/stream/s/$sid/subtitles/$selectedIdx/$ext?st=${Uri.encodeQueryComponent(st)}';
    }

    final reasons = [for (final r in (info['transcode_reasons'] as List? ?? const [])) if (r is String && r.isNotEmpty) r];
    final note = [if (playMethod.isNotEmpty) playMethod, ...reasons].join(': ');
    final result = MediaStream(
      path: server.proxyPath(streamUrl),
      offset: offsetMs,
      burnt: burnt,
      subtitleFile: subtitleFile,
      note: direct && playMethod == 'DirectPlay' ? '' : note,
    );
    // Kodi keeps the previous stream if negotiation fails. A new generation
    // can also keep its server session, including after a change of quality.
    final next = _ActiveStream(sid, st, at);
    if (latest) {
      final previous = _active[session];
      _active[session] = next;
      _retiring.remove(sid);
      if (previous != null && previous.sid != sid) _retire(previous);
    } else {
      _retire(next);
    }
    return result;
  }

  @override
  String sessionPath(String path, String session) {
    final active = _active[session];
    if (active == null || path.contains('st=')) return path;
    return '$path${path.contains('?') ? '&' : '?'}st=${Uri.encodeQueryComponent(active.token)}';
  }

  @override
  Future<void> stopStream(String session) async {
    _requests.cancel(session);
    final active = _active.remove(session);
    if (active != null) {
      await _finalProgress(active);
      await _teardown(active);
    }
    await _flushRetiring();
  }

  @override
  Future<void> report({
    required Item item,
    required String session,
    String? entry,
    required PlayState state,
    required int time,
    required int duration,
  }) async {
    if (state == PlayState.stopped) _requests.cancel(session);
    final posMs = duration > 0 ? min(time, duration) : time;
    final active = _active[session];
    if (active == null) return;
    active.lastPositionMs = posMs;
    if (state == PlayState.stopped) {
      _active.remove(session);
      await _finalProgress(active);
      _retire(active, delay: const Duration(seconds: 2));
      return;
    }
    // New stream is running; Kodi has already closed any replaced stream.
    if (_retiring.isNotEmpty) unawaited(_flushRetiring());
    await server.send(
      'POST',
      '/stream/s/${active.sid}/progress',
      params: {'st': active.token},
      body: {
        'position_ticks': posMs * convert.ticksPerMs,
        'is_paused': state == PlayState.paused,
        'ended': false,
      },
      absorbProfileToken: true,
    );
  }

  @override
  Future<void> saveTrack(Item item, int version, TrackKind kind, int id) async => choices.save(item, version, kind, id);

  @override
  Future<Thumbs?> thumbs(Item item, int version) async {
    final fileId = _fileOf(item, version);
    Json qv;
    try {
      qv = ((await api.get(server, '/media/$fileId/quickview')) as Map).cast();
    } catch (_) {
      return null;
    }
    final levels = jsonList(qv['levels']);
    if (levels.isEmpty) return null;
    // Prefer the higher-detail complete level; fall back to the first usable one.
    final level = levels.where((l) => l['level'] == 'fine' && l['complete'] == true).firstOrNull ??
        levels.where((l) => l['complete'] == true).firstOrNull ??
        levels.first;
    final cols = jsonInt(level['grid_cols']) ?? 0;
    final rows = jsonInt(level['grid_rows']) ?? 0;
    final width = jsonInt(level['frame_width']) ?? 0;
    final height = jsonInt(level['frame_height']) ?? 0;
    final count = jsonInt(level['frame_count']) ?? 0;
    final spacingMs = jsonInt(level['spacing_ms']) ?? 0;
    final sheetCount = jsonInt(level['sheet_count']) ?? 0;
    final template = level['sheet_url'] as String? ?? '';
    if (cols <= 0 || rows <= 0 || width <= 0 || height <= 0 || count <= 0 || spacingMs <= 0 || template.isEmpty) {
      return null;
    }
    String sheet(int index) => server.url(template.replaceAll('{ext}', 'webp').replaceAll('{n}', '$index'));
    final ownOrigin = server.sameOrigin(Uri.parse(sheet(0)));
    return TileSheetThumbs(
      columns: cols,
      rows: rows,
      width: width,
      height: height,
      count: count,
      intervalMs: spacingMs,
      headers: ownOrigin ? server.mediaHeaders : null,
      sheetUrl: (index) {
        if (sheetCount > 0 && index >= sheetCount) return null;
        final url = sheet(index);
        if (ownOrigin && !server.sameOrigin(Uri.parse(url))) return null;
        return url;
      },
    );
  }

  @override
  Future<bool> ensureWatched(Item item, [int version = 0]) async {
    if (convert.seasonOf(item.id) != null) return false;
    final fileId = item.versions?.elementAtOrNull(version)?.file?.id;
    if (fileId == null) return false;
    try {
      final prog = await server.get('/media/$fileId/progress') as Map?;
      if (prog?['completed'] == true) return false;
    } catch (_) {}
    await server.send('PUT', '/media/$fileId/watched', body: {'watched': true});
    server.cache.clear();
    return true;
  }
}
