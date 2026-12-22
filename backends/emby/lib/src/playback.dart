// The player's requests to an Emby server: play queues, streams, reports of
// how far playback got, track choices and scrub previews.
//
// Emby keeps no play queue, so the order of what plays lives here: a queue's
// id says what it was built from, so a restarted app rebuilds it. The player's
// session id doubles as Emby's PlaySessionId, which ties reports and
// conversions to one playback.

import 'dart:math';

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'api.dart' as api;
import 'client.dart';
import 'convert.dart';

const _ticks = 10000;

/// Emby reads no limit as a low one, so Original asks for this much.
const _unlimited = 200000000;

/// Emby's names for what the box plays, where they differ from FFmpeg's.
final _audio = audioCodecs.map((c) => c == 'dca' ? 'dca,dts' : (c == 'pcm' ? 'pcm_s16le,pcm_s24le' : c)).join(',');
final _subtitles = {
  for (final c in subtitleCodecs)
    ...switch (c) { 'srt' => ['srt', 'subrip'], 'pgs' => ['pgs', 'pgssub'], 'vobsub' || 'dvd_subtitle' => ['dvdsub'], 'webvtt' => ['vtt'], _ => [c] },
}.toList();

/// Subtitle files Emby can serve from a conversion's start.
const _textFiles = {'srt', 'ass', 'ssa', 'vtt', 'webvtt'};

/// What a conversion may hold, first choice first: Emby converts to the first
/// codec and keeps tracks in the others.
const _convertVideo = ['h264', 'hevc', 'av1', 'vp9'];
const _convertAudio = 'eac3,ac3,aac,dts,truehd,flac,opus,mp3';

/// What the box plays, for conversions into Matroska over HTTP.
Json _deviceProfile(List<String> video) => {
      'Name': 'Kodi',
      'DirectPlayProfiles': [
        {'Type': 'Video', 'VideoCodec': video.join(','), 'AudioCodec': _audio},
      ],
      'TranscodingProfiles': [
        {
          'Type': 'Video',
          'Container': 'mkv',
          'Protocol': 'http',
          'Context': 'Streaming',
          'VideoCodec': _convertVideo.where(video.contains).join(','),
          'AudioCodec': _convertAudio,
        },
      ],
      'SubtitleProfiles': [for (final f in _subtitles) {'Format': f, 'Method': 'Embed'}],
      'CodecProfiles': [],
      'ContainerProfiles': [],
    };

/// What each session plays, for its reports.
class _Playing {
  _Playing(this.item, this.source, this.method, this.audio, this.subtitle);
  final String item, source, method;
  int audio, subtitle;
  bool started = false;
}

class EmbyPlayback implements PlaybackBackend {
  EmbyPlayback(this.server, {TrackChoices? choices}) : choices = choices ?? TrackChoices();
  final Server server;
  final TrackChoices choices;
  final _queues = LocalQueue<String>();
  final _requests = StreamRequests();
  final _playing = <String, _Playing>{};

  Params get _user => {'UserId': server.userId};

  Future<List<String>> _ids(String path, [Params params = const {}]) async {
    final r = await server.get(path, {..._user, ...params, 'EnableImages': false, 'EnableUserData': false});
    return [for (final i in jsonList((r as Map)['Items'])) if (!missing(i)) '${i['Id']}'];
  }

  Future<List<String>> _loadOrder(String kind, String ref) => switch (kind) {
        'item' => Future.value([ref]),
        'show' => _ids('/Shows/$ref/Episodes'),
        'collection' => _ids('${server.user}/Items', {'ParentId': ref, 'SortBy': 'PremiereDate,SortName'}),
        'playlist' => _ids('/Playlists/$ref/Items'),
        _ => throw StateError('unknown play queue $kind:$ref'),
      };

  /// Entries are positions in the order, so a title can appear twice.
  Future<Queue> _windowOf(String id, QueueOrder<String> order, int at) async {
    final (:start, :slice) = _queues.slice(order, at);
    final byId = <String, Json>{};
    if (slice.isNotEmpty) {
      final r = await server.get('${server.user}/Items', {'Ids': slice.toSet().join(','), 'Fields': api.list});
      for (final i in jsonList((r as Map)['Items'])) {
        byId['${i['Id']}'] = i;
      }
    }
    return Queue(
      id: id,
      total: order.entries.length,
      shuffled: order.shuffled,
      start: start,
      entries: [
        for (final (i, itemId) in slice.indexed)
          if (byId[itemId] case final j?) QueueEntry('${start + i}', item(j)),
      ],
    );
  }

  @override
  Future<({Queue queue, QueueEntry first})> queue(QueueSource source) async {
    String id;
    var first = 0;
    switch (source) {
      case ItemSource(item: final ref, :final continuous):
        final j = (await server.get('${server.user}/Items/$ref')) as Map;
        id = continuous && j['Type'] == 'Episode' && j['SeriesId'] != null ? 'show:${j['SeriesId']}' : 'item:$ref';
        first = max(0, (await _queues.order(id, _loadOrder)).entries.indexOf(ref));
      case CollectionSource(:final collection, :final shuffle):
        id = shuffle ? await _queues.shuffled('collection:$collection', _loadOrder) : 'collection:$collection';
      case PlaylistSource(:final playlist, :final shuffle):
        id = shuffle ? await _queues.shuffled('playlist:$playlist', _loadOrder) : 'playlist:$playlist';
    }
    final o = await _queues.order(id, _loadOrder);
    if (o.entries.isEmpty) throw StateError('the play queue is empty');
    final q = await _windowOf(id, o, first);
    final entry = q.entries.where((e) => e.entry == '$first').firstOrNull ?? q.entries.firstOrNull;
    if (entry == null) throw StateError('the play queue is empty');
    return (queue: q, first: entry);
  }

  @override
  Future<Queue> around(String queue, [String? entry]) async =>
      _windowOf(queue, await _queues.order(queue, _loadOrder), entry == null ? 0 : (int.tryParse(entry) ?? 0));

  Version _sourceOf(Item item, int version) {
    final versions = item.versions ?? const [];
    final v = version < versions.length ? versions[version] : null;
    if (v?.file == null) throw StateError('${item.id} has no version $version');
    return v!;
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
    final v = _sourceOf(item, version);
    if (direct) {
      _requests.cancel(session);
      _playing[session] = _Playing(item.id, v.id, 'DirectPlay', audio, subtitle);
      return MediaStream(path: '${v.file!.path}&PlaySessionId=$session', burnt: false, note: '');
    }
    // A stream starts at a whole second, as the player offsets Kodi's clock by.
    final start = at ~/ 1000 * 1000 * _ticks;
    // Emby would burn a subtitle file into the video; Kodi loads it from
    // where the stream starts.
    final side = (v.subtitles ?? const <SubtitleStream>[]).where((s) => s.id == subtitle && s.file != null && _textFiles.contains(s.codec)).firstOrNull;
    final inside = side == null ? subtitle : 0;
    final video = decoders != null ? hardwareCodecs.where(decoders.contains).toList() : hardwareCodecs;
    final bitrate = quality.kbps == original ? _unlimited : quality.kbps * 1000;
    final (:value, :latest) = await _requests.resolve(session, server.send('POST', '/Items/${item.id}/PlaybackInfo', body: {
      'DeviceProfile': _deviceProfile(video),
      'EnableDirectPlay': false,
      'EnableDirectStream': false,
      'EnableTranscoding': true,
      'AllowVideoStreamCopy': true,
      'AllowAudioStreamCopy': true,
      'AutoOpenLiveStream': false,
    }, params: {
      ..._user,
      'MediaSourceId': v.id,
      if (audio != 0) 'AudioStreamIndex': audio - 1,
      'SubtitleStreamIndex': inside == 0 ? -1 : inside - 1,
      'MaxStreamingBitrate': bitrate,
      'StartTimeTicks': start,
    }));
    final info = value as Map;
    final sources = jsonList(info['MediaSources']);
    final s = sources.where((m) => m['Id'] == v.id).firstOrNull ?? sources.firstOrNull;
    final transcoding = s?['TranscodingUrl'] as String?;
    if (transcoding == null) throw Exception('Emby can’t convert this item');
    // The path is the server's own, without the prefix a reverse proxy adds.
    // The proxy authorises Kodi's requests.
    final url = Uri.parse(transcoding);
    final query = Map<String, String>.of(url.queryParameters)
      ..remove('api_key')
      ..['PlaySessionId'] = session
      ..['StartTimeTicks'] = '$start';
    final size = quality.resolution.split('x');
    if (size.length == 2) {
      query['MaxWidth'] = size[0];
      query['MaxHeight'] = size[1];
    }
    if (latest) _playing[session] = _Playing(item.id, v.id, 'Transcode', audio, subtitle);
    return MediaStream(
      path: Uri(path: url.path, queryParameters: query).toString(),
      burnt: inside != 0 && query['SubtitleMethod'] == 'Encode',
      subtitleFile: side?.file!.replaceFirst('/0/Stream.', '/$start/Stream.'),
      note: query['TranscodeReasons'] ?? '',
    );
  }

  @override
  String sessionPath(String path, String session) => path;

  @override
  Future<void> stopStream(String session) async {
    _requests.cancel(session);
    try {
      await server.send('DELETE', '/Videos/ActiveEncodings', params: {'DeviceId': server.deviceId, 'PlaySessionId': session});
    } catch (e) {
      debug('playback: stop stream: $e');
    }
  }

  /// A playback started before the app restarted, with the tracks the server
  /// remembers from its reports.
  _Playing _pickedUp(Item item) {
    final v = item.versions?.firstOrNull;
    final audio = v?.audio?.where((s) => s.selected).firstOrNull, subtitle = v?.subtitles?.where((s) => s.selected).firstOrNull;
    return _Playing(item.id, v?.id ?? item.id, 'DirectPlay', audio?.id ?? 0, subtitle?.id ?? 0);
  }

  @override
  Future<void> report({required Item item, required String session, String? entry, required PlayState state, required int time, required int duration}) async {
    final p = _playing[session] ??= _pickedUp(item);
    final at = duration > 0 ? min(time, duration) : time;
    final body = {
      'ItemId': item.id,
      'MediaSourceId': p.source,
      'PlaySessionId': session,
      'PositionTicks': at * _ticks,
      'IsPaused': state == PlayState.paused,
      'PlayMethod': p.method,
      'CanSeek': true,
      if (p.audio != 0) 'AudioStreamIndex': p.audio - 1,
      'SubtitleStreamIndex': p.subtitle == 0 ? -1 : p.subtitle - 1,
    };
    if (state == PlayState.stopped) {
      _requests.cancel(session);
      _playing.remove(session);
      await server.send('POST', '/Sessions/Playing/Stopped', body: body);
      return;
    }
    final path = p.started ? '/Sessions/Playing/Progress' : '/Sessions/Playing';
    await server.send('POST', path, body: body);
    p.started = true;
  }

  /// Emby keeps the tracks a playback reports, so its reports follow the choice.
  @override
  Future<void> saveTrack(Item item, int version, TrackKind kind, int id) async {
    choices.save(item, version, kind, id);
    final source = _sourceOf(item, version).id;
    for (final p in _playing.values.where((p) => p.item == item.id && p.source == source)) {
      if (kind == TrackKind.audio) {
        p.audio = id;
      } else {
        p.subtitle = id;
      }
    }
  }

  /// The OSD shows previews this wide, as Emby makes them.
  @override
  Future<Thumbs?> thumbs(Item item, int version) async => Bif.parse(await server.bytes('/Videos/${_sourceOf(item, version).file!.id}/index.bif', {'Width': 320}));

  @override
  Future<bool> ensureWatched(Item item, [int version = 0]) async {
    final j = (await server.get('${server.user}/Items/${item.id}')) as Map;
    if ((j['UserData'] as Map?)?['Played'] == true) return false;
    await server.send('POST', '${server.user}/PlayedItems/${item.id}');
    server.cache.clear();
    return true;
  }
}
