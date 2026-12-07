// The player's requests to Plex Media Server: play queues, stream decisions,
// timeline reports, track choices and BIF scrub previews.
//
// Streams follow PM4K's plexnet/plexplayer.py. Kodi reads HTTP MKV streams
// through the proxy. Limit the profile to supported codecs and request
// Plex's decision before playback so refusals include a reason. The
// add-on adds streamOffset to Kodi's stream-relative clock. Seeks and
// track changes reuse the session with a new stream; direct playback also
// requests a decision for its session.

import 'dart:math';
import 'dart:typed_data';

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'api.dart' as api;
import 'client.dart';
import 'convert.dart';


final _audio = audioCodecs.join(',');
final _subtitles = subtitleCodecs.join(',');
String _profileExtra(String video) =>
    'add-transcode-target(type=videoProfile&context=streaming&protocol=http&container=mkv'
    '&videoCodec=$video&audioCodec=$_audio&subtitleCodec=$_subtitles)';

/// Entries each side of the centre in a play queue reply; the server caps a reply at 200.
const _window = 25;

class PlexPlayback implements PlaybackBackend {
  PlexPlayback(this.server);
  final Server server;

  /// Version [index] and its file, which is a Plex part.
  (Version, FileRef) _file(Item item, int index) {
    final versions = item.versions ?? const [];
    final version = index < versions.length ? versions[index] : null;
    if (version?.file == null) throw StateError('${item.id} has no version $index');
    return (version!, version.file!);
  }

  String _library(String path) => 'server://${server.id}/com.plexapp.plugins.library$path';

  @override
  Future<({Queue queue, QueueEntry first})> queue(QueueSource source) async {
    final params = <String, Object?>{'type': 'video', 'window': _window};
    switch (source) {
      case ItemSource(:final item, :final continuous):
        params['uri'] = _library('/library/metadata/$item');
        if (continuous) params['continuous'] = 1;
      case CollectionSource(:final collection, :final shuffle):
        params['uri'] = _library('/library/collections/$collection/children');
        if (shuffle) params['shuffle'] = 1;
      case PlaylistSource(:final playlist, :final shuffle):
        params['playlistID'] = playlist;
        if (shuffle) params['shuffle'] = 1;
    }
    final mc = await server.get('/playQueues', params, 'POST');
    final q = _fromReply(mc);
    final selected = '${mc['playQueueSelectedItemID']}';
    final first = q.entries.where((e) => e.entry == selected).firstOrNull ?? q.entries.firstOrNull;
    if (first == null) throw StateError('the play queue is empty');
    return (queue: q, first: first);
  }

  @override
  Future<Queue> around(String queue, [String? entry]) async => _fromReply(await server.get('/playQueues/$queue', {'window': _window, 'center': entry}));

  /// Without a centre the window surrounds the selected entry, whose position the reply gives.
  Queue _fromReply(Json mc) {
    final items = [for (final m in (mc['Metadata'] as List? ?? const [])) m as Json];
    final at = items.indexWhere((m) => m['playQueueItemID'] == mc['playQueueSelectedItemID']);
    final offset = mc['playQueueSelectedItemOffset'] as int?;
    return Queue(
      id: '${mc['playQueueID'] ?? 0}',
      total: mc['playQueueTotalCount'] as int? ?? items.length,
      shuffled: mc['playQueueShuffled'] == true,
      start: at >= 0 && offset != null ? max(0, offset - at) : 0,
      entries: [for (final m in items) QueueEntry('${m['playQueueItemID']}', item(m))],
    );
  }

  @override
  Future<MediaStream> stream({required Item item, required int version, required String session, required int at, required bool direct, required Quality quality, List<String>? decoders, required int audio, required int subtitle}) async {
    final (v, part) = _file(item, version);
    if (!direct) {
      final t = await _transcode(item.id, session, at / 1000, quality, decoders, version);
      return MediaStream(path: t.path, burnt: t.burnt, note: t.decision);
    }
    // A session keeps Plex from ending this stream when the user opens another
    // file. A declined decision does not prevent Kodi from requesting the file.
    String? declined;
    try {
      declined = await _directPlay(item.id, session, v, version);
    } catch (e) {
      declined = '$e';
    }
    return MediaStream(path: sessionPath(part.path, session), burnt: false, note: declined != null ? 'Plex declined the direct play: $declined' : '');
  }

  Future<({String path, bool burnt, String decision})> _transcode(String ratingKey, String session, double offset, Quality q, List<String>? decoders, int mediaIndex) async {
    final video = (decoders != null ? hardwareCodecs.where(decoders.contains) : hardwareCodecs).join(',');
    final params = <String, String>{
      'path': '/library/metadata/$ratingKey',
      'mediaIndex': '$mediaIndex',
      'partIndex': '0',
      'protocol': 'http',
      'offset': '${offset < 0 ? 0 : offset.floor()}',
      'fastSeek': '1',
      'copyts': '1',
      'directPlay': '0',
      'directStream': '1',
      'directStreamAudio': '1',
      'maxVideoBitrate': '${q.kbps}',
      'videoResolution': q.resolution,
      'subtitles': 'auto',
      'location': server.local ? 'lan' : 'wan',
      'session': session,
      'X-Plex-Session-Identifier': session,
      'X-Plex-Client-Profile-Name': 'Generic',
      'X-Plex-Client-Profile-Extra': _profileExtra(video),
    };
    Json d;
    try {
      d = await server.get('/video/:/transcode/universal/decision', params);
    } on PlexError catch (e) {
      if (e.status == 400) throw Exception('Plex can’t convert this item');
      rethrow;
    }
    final code = d['generalDecisionCode'] as int? ?? 0;
    final text = d['generalDecisionText'] as String? ?? d['transcodeDecisionText'] as String? ?? '';
    if (code >= 2000) throw Exception('Plex can’t convert this item: $text');
    final streams = (((((d['Metadata'] as List?)?.firstOrNull as Map?)?['Media'] as List?)?.firstOrNull as Map?)?['Part'] as List?)?.firstOrNull as Map?;
    final burnt = ((streams?['Stream'] as List?) ?? const []).any((s) => s['streamType'] == 3 && s['selected'] == true && s['decision'] == 'burn');
    final query = Uri(queryParameters: {...params, ...server.client.identity()}).query;
    return (path: '/video/:/transcode/universal/start.mkv?$query', burnt: burnt, decision: '$code $text');
  }

  /// Request a direct-play decision tied to [session]. Without a session,
  /// another file request by the same user can end the stream. Allow the
  /// source format and all tracks because Kodi handles track selection.
  /// Returns Plex's decision summary on refusal, or null on acceptance.
  Future<String?> _directPlay(String ratingKey, String session, Version v, int mediaIndex) async {
    final codec = v.sound?.codec;
    final audio = codec != null && !audioCodecs.contains(codec) ? '$_audio,$codec' : _audio;
    final profile = 'add-settings(DirectPlayStreamSelection=true)+'
        'add-direct-play-profile(type=videoProfile&container=${v.container ?? 'mkv'}'
        '&videoCodec=${v.videoCodec ?? hardwareCodecs.join(',')}&audioCodec=$audio&subtitleCodec=$_subtitles)';
    final d = await server.get('/video/:/transcode/universal/decision', {
      'path': '/library/metadata/$ratingKey',
      'mediaIndex': '$mediaIndex',
      'partIndex': '0',
      'protocol': 'http',
      'directPlay': '1',
      'directStream': '1',
      'location': server.local ? 'lan' : 'wan',
      'X-Plex-Session-Identifier': session,
      'X-Plex-Client-Profile-Name': 'Generic',
      'X-Plex-Client-Profile-Extra': profile,
    });
    final code = d['generalDecisionCode'] as int? ?? 0;
    return code == 1000 ? null : '$code ${d['generalDecisionText'] ?? ''}'.trim();
  }

  /// Add playback session identity to a Kodi path; the proxy supplies the token.
  @override
  String sessionPath(String path, String session) {
    final query = Uri(queryParameters: {'X-Plex-Session-Identifier': session, ...server.client.identity()}).query;
    return '$path${path.contains('?') ? '&' : '?'}$query';
  }

  /// Release the server transcode so it stops counting against the user's stream limit.
  @override
  Future<void> stopStream(String session) async {
    try {
      await server.call('/video/:/transcode/universal/stop', {'session': session});
    } catch (e) {
      debug('playback: stop stream: $e');
    }
  }

  @override
  Future<void> report({required Item item, required String session, String? entry, required PlayState state, required int time, required int duration}) =>
      server.call('/:/timeline', {
        'ratingKey': item.id,
        'key': '/library/metadata/${item.id}',
        // Associate timeline reports with the session used for the Plex decision.
        'X-Plex-Session-Identifier': session,
        'playQueueItemID': entry,
        'state': state.name,
        // Clamp Kodi's clock to the duration; Plex rejects later positions with HTTP 400.
        'time': duration > 0 && time > duration ? duration : time,
        'duration': duration,
      });

  @override
  Future<void> saveTrack(Item item, int version, TrackKind kind, int id) async {
    final (_, part) = _file(item, version);
    await server.call('/library/parts/${part.id}', {kind == TrackKind.audio ? 'audioStreamID' : 'subtitleStreamID': id, 'allParts': 1}, 'PUT');
  }

  @override
  Future<Thumbs?> thumbs(Item item, int version) async {
    final (v, part) = _file(item, version);
    return v.thumbs ? Bif.load(server, part.id) : null;
  }

  @override
  Future<bool> ensureWatched(Item item) async {
    // Plex counts a play shortly after the stop report.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    final mc = await server.get('/library/metadata/${item.id}');
    final plays = (((mc['Metadata'] as List?)?.firstOrNull as Map?)?['viewCount'] as int?) ?? 0;
    if (plays > (item.plays ?? 0)) return false;
    await api.setWatched(server, item.id, true);
    return true;
  }
}

// Plex scrub previews use Roku's BIF (base index frames) format. Each media
// part has one file holding JPEGs at timestamped intervals:
//
//   0   magic 89 42 49 46 0d 0a 1a 0a
//   8   version, u32 LE
//   12  number of frames, u32 LE
//   16  timestamp multiplier in ms, u32 LE (0 means 1000)
//   64  index: (timestamp u32, offset u32) per frame, then a terminator
//       whose offset is the end of the last frame
class Bif implements Thumbs {
  Bif._(this._data, this._index, this._count, this._interval);
  final Uint8List _data;
  final ByteData _index;
  final int _count, _interval;

  static Future<Bif?> load(Server server, String partId) async {
    final data = await server.client.bytes(Uri.parse(server.url('/library/parts/$partId/indexes/sd')), headers: {'X-Plex-Token': server.token});
    if (data == null || data.length < 64) return null;
    final view = ByteData.sublistView(data);
    if (view.getUint32(0) != 0x89424946) return null;
    final count = view.getUint32(12, Endian.little);
    final interval = view.getUint32(16, Endian.little);
    final indexEnd = 64 + (count + 1) * 8;
    if (count == 0 || indexEnd > data.length) return null;
    return Bif._(data, ByteData.sublistView(data, 64, indexEnd), count, interval == 0 ? 1000 : interval);
  }

  @override
  Frame? frameAt(double seconds) {
    if (!seconds.isFinite) return null;
    final s = seconds < 0 ? 0.0 : seconds;
    final t = s * 1000 / _interval;
    var lo = 0, hi = _count - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_index.getUint32(mid * 8, Endian.little) <= t) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    final start = _index.getUint32(lo * 8 + 4, Endian.little);
    final end = _index.getUint32((lo + 1) * 8 + 4, Endian.little);
    if (start < 64 + _index.lengthInBytes || end <= start || end > _data.length) return null;
    // The image cache can keep this JPEG after playback releases the BIF file.
    return BytesFrame(_data.sublist(start, end));
  }
}
