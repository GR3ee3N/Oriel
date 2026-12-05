// The player's requests to a Jellyfin server: play queues, streams, reports
// of how far playback got, track choices and trickplay scrub previews.
//
// Jellyfin keeps no play queue, so the order of what plays lives here: a
// queue's id says what it was built from, so a restarted app rebuilds it.
// The player's session id doubles as Jellyfin's PlaySessionId, which ties
// reports and conversions to one playback.

import 'dart:math';

import 'package:oriel_media/oriel_media.dart' hide Stream;
import 'package:oriel_media/oriel_media.dart' as media show Stream;

import 'api.dart' as api;
import 'client.dart';
import 'convert.dart';

const _ticks = 10000;

/// Entries each side of the centre in a window.
const _window = 25;

/// Jellyfin reads no limit as a low one, so Original asks for this much.
const _unlimited = 200000000;

/// Jellyfin's names for what the box plays, where they differ from FFmpeg's.
final _audio = audioCodecs.map((c) => c == 'dca' ? 'dts' : (c == 'pcm' ? 'pcm_s16le,pcm_s24le' : c)).join(',');
final _subtitles = {
  for (final c in subtitleCodecs)
    ...switch (c) { 'srt' => ['srt', 'subrip'], 'pgs' => ['pgssub'], 'vobsub' || 'dvd_subtitle' => ['dvdsub'], 'webvtt' => ['vtt'], _ => [c] },
}.toList();

/// What a conversion may hold, first choice first: Jellyfin converts to the
/// first codec and keeps tracks in the others. A conversion's URL repeats
/// these lists, and Jellyfin refuses lists over 40 characters.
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

/// A queue's whole order, as item ids.
typedef _Order = ({List<String> ids, bool shuffled});

/// What each session plays, for its reports.
class _Playing {
  _Playing(this.source, this.method, this.audio, this.subtitle);
  final String source, method;
  final int audio, subtitle;
  bool started = false;
}

String _uuid() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

class JellyfinPlayback implements PlaybackBackend {
  JellyfinPlayback(this.server, {TrackChoices? choices}) : choices = choices ?? TrackChoices();
  final Server server;
  final TrackChoices choices;
  final _orders = <String, _Order>{};
  final _playing = <String, _Playing>{};

  Params get _user => {'userId': server.userId};

  Future<List<String>> _ids(String path, [Params params = const {}]) async {
    final r = await server.get(path, {..._user, ...params, 'Fields': 'Id', 'EnableImages': false, 'EnableUserData': false});
    return [for (final i in jsonList((r as Map)['Items'])) i['Id'] as String];
  }

  /// The order a queue id names: `item:`, `show:`, `collection:` or `playlist:`.
  Future<_Order> _order(String id) async {
    final known = _orders[id];
    if (known != null) return known;
    final at = id.indexOf(':');
    if (at <= 0) throw StateError('unknown play queue $id');
    final kind = id.substring(0, at), ref = id.substring(at + 1);
    final ids = switch (kind) {
      'item' => [ref],
      'show' => await _ids('/Shows/$ref/Episodes'),
      'collection' => await _ids('/Items', {'ParentId': ref, 'SortBy': 'PremiereDate,SortName'}),
      'playlist' => await _ids('/Playlists/$ref/Items'),
      _ => throw StateError('unknown play queue $id'),
    };
    return _orders[id] = (ids: ids, shuffled: false);
  }

  /// Entries are positions in the order, so a title can appear twice.
  Future<Queue> _windowOf(String id, _Order order, int at) async {
    final start = min(max(0, at - _window), order.ids.length);
    final end = min(order.ids.length, max(start, at + _window + 1));
    final slice = order.ids.sublist(start, end);
    final byId = <String, Json>{};
    if (slice.isNotEmpty) {
      final r = await server.get('/Items', {..._user, 'Ids': slice.toSet().join(','), 'Fields': api.list});
      for (final i in jsonList((r as Map)['Items'])) {
        byId[i['Id'] as String] = i;
      }
    }
    return Queue(
      id: id,
      total: order.ids.length,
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
        final j = (await server.get('/Items/$ref', {..._user, 'Fields': 'Id'})) as Map;
        id = continuous && j['Type'] == 'Episode' && j['SeriesId'] != null ? 'show:${j['SeriesId']}' : 'item:$ref';
        first = max(0, (await _order(id)).ids.indexOf(ref));
      case CollectionSource(:final collection, :final shuffle):
        id = await _source('collection:$collection', shuffle);
      case PlaylistSource(:final playlist, :final shuffle):
        id = await _source('playlist:$playlist', shuffle);
    }
    final o = await _order(id);
    if (o.ids.isEmpty) throw StateError('the play queue is empty');
    final q = await _windowOf(id, o, first);
    final entry = q.entries.where((e) => e.entry == '$first').firstOrNull ?? q.entries.firstOrNull;
    if (entry == null) throw StateError('the play queue is empty');
    return (queue: q, first: entry);
  }

  /// A shuffled order exists only in this run of the app.
  Future<String> _source(String id, bool shuffled) async {
    if (!shuffled) return id;
    final mixed = 'shuffle:${_uuid()}';
    _orders[mixed] = (ids: shuffle((await _order(id)).ids), shuffled: true);
    return mixed;
  }

  @override
  Future<Queue> around(String queue, [String? entry]) async => _windowOf(queue, await _order(queue), entry == null ? 0 : (int.tryParse(entry) ?? 0));

  Version _sourceOf(Item item, int version) {
    final versions = item.versions ?? const [];
    final v = version < versions.length ? versions[version] : null;
    if (v?.file == null) throw StateError('${item.id} has no version $version');
    return v!;
  }

  @override
  Future<media.Stream> stream({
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
      _playing[session] = _Playing(v.id, 'DirectPlay', audio, subtitle);
      return media.Stream(path: '${v.file!.path}&PlaySessionId=$session', burnt: false, note: '');
    }
    final video = decoders != null ? hardwareCodecs.where(decoders.contains).toList() : hardwareCodecs;
    final bitrate = quality.kbps == original ? _unlimited : quality.kbps * 1000;
    final info = (await server.send('POST', '/Items/${item.id}/PlaybackInfo', body: {
      'DeviceProfile': _deviceProfile(video),
      'EnableDirectPlay': false,
      'EnableDirectStream': true,
      'EnableTranscoding': true,
      'AllowVideoStreamCopy': true,
      'AllowAudioStreamCopy': true,
      'AutoOpenLiveStream': false,
    }, params: {
      ..._user,
      'MediaSourceId': v.id,
      if (audio != 0) 'AudioStreamIndex': audio - 1,
      'SubtitleStreamIndex': subtitle == 0 ? -1 : subtitle - 1,
      'MaxStreamingBitrate': bitrate,
      'StartTimeTicks': at * _ticks,
    })) as Map;
    final sources = jsonList(info['MediaSources']);
    final s = sources.where((m) => m['Id'] == v.id).firstOrNull ?? sources.firstOrNull;
    final transcoding = s?['TranscodingUrl'] as String?;
    if (transcoding == null) throw Exception('Jellyfin can’t convert this item');
    final base = Uri.parse(server.address.endsWith('/') ? server.address : '${server.address}/');
    final url = base.resolve(transcoding);
    // The proxy authorises Kodi's requests; the start is whole seconds, as
    // the player offsets Kodi's clock by.
    final query = Map<String, String>.of(url.queryParameters)
      ..remove('ApiKey')
      ..['PlaySessionId'] = session
      ..['StartTimeTicks'] = '${at ~/ 1000 * 1000 * _ticks}';
    final size = quality.resolution.split('x');
    if (size.length == 2) {
      query['MaxWidth'] = size[0];
      query['MaxHeight'] = size[1];
    }
    var path = url.replace(queryParameters: query).toString().substring(url.origin.length);
    final prefix = base.path.endsWith('/') ? base.path.substring(0, base.path.length - 1) : base.path;
    if (prefix.isNotEmpty && (path == prefix || path.startsWith('$prefix/') || path.startsWith('$prefix?'))) {
      path = path.substring(prefix.length);
      if (path.isEmpty || !path.startsWith('/')) path = '/$path';
    }
    _playing[session] = _Playing(v.id, 'Transcode', audio, subtitle);
    return media.Stream(
      path: path,
      burnt: subtitle != 0 && query['SubtitleMethod'] == 'Encode',
      note: query['TranscodeReasons'] ?? '',
    );
  }

  @override
  String sessionPath(String path, String session) => path;

  @override
  Future<void> stopStream(String session) async {
    try {
      await server.send('DELETE', '/Videos/ActiveEncodings', params: {'DeviceId': server.deviceId, 'PlaySessionId': session});
    } catch (_) {}
  }

  @override
  Future<void> report({required Item item, required String session, String? entry, required PlayState state, required int time, required int duration}) async {
    final p = _playing[session] ??= _Playing(item.versions?.firstOrNull?.id ?? item.id, 'DirectPlay', 0, 0);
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
      _playing.remove(session);
      await server.send('POST', '/Sessions/Playing/Stopped', body: body);
      return;
    }
    final path = p.started ? '/Sessions/Playing/Progress' : '/Sessions/Playing';
    p.started = true;
    await server.send('POST', path, body: body);
  }

  @override
  Future<void> saveTrack(Item item, int version, TrackKind kind, int id) async => choices.save(item, version, kind, id);

  @override
  Future<Thumbs?> thumbs(Item item, int version) => _Trickplay.load(server, item.id, _sourceOf(item, version).id);

  @override
  Future<bool> ensureWatched(Item item) async {
    final j = (await server.get('/Items/${item.id}', {..._user, 'Fields': 'Id'})) as Map;
    if ((j['UserData'] as Map?)?['Played'] == true) return false;
    await server.send('POST', '/UserPlayedItems/${item.id}', params: _user);
    server.cache.clear();
    return true;
  }
}

/// The OSD shows previews this wide.
const _previewWidth = 320;

// Jellyfin's scrub previews (trickplay): JPEG sheets of frames taken at a
// fixed interval, read left to right, top to bottom. The OSD shows a frame
// as one tile of its sheet, so the box decodes a sheet only when a frame
// from it shows.
class _Trickplay implements Thumbs {
  _Trickplay(this._server, this._item, this._source, this._info);
  final Server _server;
  final String _item, _source;
  final Json _info;

  static Future<Thumbs?> load(Server server, String item, String source) async {
    final j = (await server.get('/Items/$item', {'userId': server.userId, 'Fields': 'Trickplay'})) as Map;
    bool valid(Json s) =>
        ((s['Width'] as num?)?.toInt() ?? 0) > 0 &&
        ((s['Height'] as num?)?.toInt() ?? 0) > 0 &&
        ((s['TileWidth'] as num?)?.toInt() ?? 0) > 0 &&
        ((s['TileHeight'] as num?)?.toInt() ?? 0) > 0 &&
        ((s['ThumbnailCount'] as num?)?.toInt() ?? 0) > 0 &&
        ((s['Interval'] as num?)?.toInt() ?? 0) > 0;
    final sizes = [
      for (final s in (((j['Trickplay'] as Map?)?[source] as Map?) ?? const {}).values)
        if (s is Json && valid(s)) s,
    ]..sort((a, b) => (a['Width'] as num).compareTo(b['Width'] as num));
    // The smallest size at least as wide as the preview, else the widest.
    final info = sizes.where((s) => (s['Width'] as num) >= _previewWidth).firstOrNull ?? sizes.lastOrNull;
    if (info == null) return null;
    return _Trickplay(server, item, source, info);
  }

  @override
  Frame? frameAt(double seconds) {
    if (!seconds.isFinite) return null;
    final s = seconds < 0 ? 0.0 : seconds;
    int n(String k) => (_info[k] as num).toInt();
    final cols = n('TileWidth'), rows = n('TileHeight');
    final perSheet = cols * rows;
    final i = (s * 1000 / n('Interval')).floor().clamp(0, n('ThumbnailCount') - 1);
    final place = i % perSheet;
    return Frame(
      url: _server.url('/Videos/$_item/Trickplay/${n('Width')}/${i ~/ perSheet}.jpg', {'MediaSourceId': _source}),
      headers: {'Authorization': _server.client.authorization(_server.token)},
      tile: (column: place % cols, row: place ~/ cols, columns: cols, width: n('Width'), height: n('Height')),
    );
  }
}
