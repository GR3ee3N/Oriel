// The player's requests to a Silo server: play queues, playback sessions,
// progress reports, track choices and scrub previews.
//
// Silo keeps no play queue, so the order of what plays lives here: a
// queue's id says what it was built from, so a restarted app rebuilds it.
// Each stream Kodi plays is a Silo playback session, started with what the
// box can play. Silo ends a session that hears nothing for about 45
// seconds; the player reports every 10.

import 'dart:convert';
import 'dart:math';

import 'package:oriel_media/oriel_media.dart' hide Stream;
import 'package:oriel_media/oriel_media.dart' as media show Stream;

import 'catalog.dart' as catalog;
import 'client.dart';
import 'convert.dart';

/// Entries each side of the centre in a window.
const _window = 25;

/// Titles a collection queue holds at most.
const _most = 1000;

/// Silo's names for what the box plays, where they differ from FFmpeg's.
final _audio = [for (final c in audioCodecs) ...switch (c) { 'dca' => ['dts'], 'pcm' => ['pcm_s16le', 'pcm_s24le'], _ => [c] }];

/// Kodi opens these itself.
const _containers = ['mkv', 'matroska', 'webm', 'mp4', 'm4v', 'mov', 'avi', 'mpegts', 'ts', 'm2ts', 'mpeg', 'vob', 'wmv', 'asf', 'flv', 'ogg'];

/// What a conversion may hold, which Silo packs as MPEG-TS for Kodi.
const _convertVideo = ['h264', 'hevc'];

/// Silo's quality preference for a quality: 'original', or the height.
String _preference(Quality q) {
  if (q.kbps == original) return 'original';
  final size = q.resolution.split('x');
  final h = size.length == 2 ? int.tryParse(size[1]) ?? 0 : 0;
  return h >= 1080 ? '1080p' : (h >= 720 ? '720p' : '480p');
}

/// What a delivery carries to the box.
Json _delivery(List<String> containers, List<String> video, {required bool text, required bool rich, List<String> features = const []}) => {
      'enabled': true,
      'supported_on_device': true,
      'containers': containers,
      'video_codecs': video,
      'audio_decode_codecs': _audio,
      'audio_passthrough_codecs': [],
      'subtitles': {'embedded_text': rich, 'sidecar_text': text, 'ass_styling': rich, 'embedded_bitmap': rich, 'sidecar_bitmap': rich, 'font_attachments': rich},
      'features': features,
      'auth_header_refresh': true,
      'validated_claims': ['client_selected_audio_track_v1'],
      'transformations': [],
    };

/// What the box plays: the file itself when [direct], else a conversion.
/// Kodi names the codec families the box decodes but not their profiles,
/// levels or sizes, which Silo's stricter evidence tiers require.
Json _capabilities(bool direct, List<String>? decoders, String appVersion) {
  final video = decoders != null ? hardwareCodecs.where(decoders.contains).toList() : hardwareCodecs;
  return {
    'client_capabilities': {
      'video_evidence': 'declared',
      'audio_evidence': 'declared',
      'codecs_video': video,
      'codecs_video_hardware': video,
      'codecs_audio': _audio,
      'containers': direct ? _containers : ['hls'],
      'hdr': true,
      'hdr_details': {
        'hdr10': true,
        'hdr10_plus': true,
        'hlg': true,
        'dolby_vision_profiles': [5, 7, 8],
      },
    },
    'client_playback_context': {
      'protocol_version': 3,
      'form_factor': 'tv',
      'app_version': appVersion,
      'device': {'platform': 'kodi'},
      'output': {},
      'deliveries': direct
          ? {'original_http': _delivery(_containers, video, text: true, rich: true)}
          // Silo accepts an HLS delivery only when its containers name `hls`;
          // `hls_copy_mpegts_v1` sets the segments' format.
          : {'hls': _delivery(['hls'], _convertVideo.where(video.contains).toList(), text: true, rich: false, features: ['hls_copy_mpegts_v1'])},
    },
  };
}

String _uuid() {
  final r = Random.secure();
  final b = List.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// One Silo playback session, behind a player session.
class _Playing {
  _Playing(this.sid, this.plan, this.position);
  final String sid;
  final Json plan;

  /// Progress reports count up within a session.
  int sequence = 0;

  /// Seconds on the title's timeline.
  double position;
}

/// A queue's whole order.
typedef _Order = ({List<Item> items, bool shuffled});

class SiloPlayback implements PlaybackBackend {
  SiloPlayback(this.server, {TrackChoices? choices}) : choices = choices ?? TrackChoices();
  final Server server;
  final TrackChoices choices;
  final _orders = <String, _Order>{};
  final _playing = <String, _Playing>{};
  Future<({String id, List<String> features})>? _installation;

  /// The server's playback installation and what it supports, asked once.
  Future<({String id, List<String> features})> _install() => _installation ??= () async {
        try {
          final c = (await server.get('/playback/capabilities')) as Map;
          return (id: c['installation_id'] as String, features: (c['features'] as List? ?? const []).cast<String>());
        } catch (_) {
          _installation = null;
          rethrow;
        }
      }();

  /// Every episode of a show in order, specials last.
  Future<List<Item>> _episodes(String show) async {
    final items = (await catalog.seasons(server, show)).items;
    final ordered = [...items.where((s) => (s.number ?? 0) > 0), ...items.where((s) => s.number == 0)];
    return [for (final list in await [for (final s in ordered) catalog.episodes(server, show, s)].wait) ...list];
  }

  /// The order a queue id names: `item:`, `show:` or `collection:`.
  Future<_Order> _order(String id) async {
    final known = _orders[id];
    if (known != null) return known;
    final at = id.indexOf(':');
    if (at <= 0) throw StateError('unknown play queue $id');
    final kind = id.substring(0, at), ref = id.substring(at + 1);
    final items = switch (kind) {
      'item' => [item(await catalog.detail(server, ref))],
      'show' => await _episodes(ref),
      'collection' => (await catalog.browse(server, catalog.collectionRequest(ref), 0, _most)).items,
      _ => throw StateError('unknown play queue $id'),
    };
    return _orders[id] = (items: items, shuffled: false);
  }

  /// Entries are positions in the order, so a title can appear twice.
  Queue _windowOf(String id, _Order o, int at) {
    final start = min(max(0, at - _window), o.items.length);
    final end = min(o.items.length, max(start, at + _window + 1));
    final slice = o.items.sublist(start, end);
    return Queue(id: id, total: o.items.length, shuffled: o.shuffled, start: start, entries: [for (final (i, it) in slice.indexed) QueueEntry('${start + i}', it)]);
  }

  @override
  Future<({Queue queue, QueueEntry first})> queue(QueueSource source) async {
    String id;
    var first = 0;
    switch (source) {
      case ItemSource(item: final ref, :final continuous):
        final parent = continuous ? await catalog.detail(server, ref) : null;
        id = parent?['type'] == 'episode' && parent?['series_id'] != null ? 'show:${parent!['series_id']}' : 'item:$ref';
        first = max(0, (await _order(id)).items.indexWhere((i) => i.id == ref));
      case CollectionSource(:final collection, shuffle: final mixed):
        id = 'collection:$collection';
        if (mixed) {
          // A shuffled order exists only in this run of the app.
          final items = shuffle((await _order(id)).items);
          id = 'shuffle:${_uuid()}';
          _orders[id] = (items: items, shuffled: true);
        }
      case PlaylistSource():
        throw StateError('Silo has no playlists');
    }
    final o = await _order(id);
    if (o.items.isEmpty) throw StateError('the play queue is empty');
    final q = _windowOf(id, o, first);
    return (queue: q, first: q.entries.where((e) => e.entry == '$first').firstOrNull ?? q.entries.first);
  }

  @override
  Future<Queue> around(String queue, [String? entry]) async => _windowOf(queue, await _order(queue), entry == null ? 0 : (int.tryParse(entry) ?? 0));

  String _fileOf(Item item, int version) {
    final versions = item.versions ?? const [];
    final file = version < versions.length ? versions[version].file : null;
    if (file == null) throw StateError('${item.id} has no version $version');
    return file.id;
  }

  /// End a Silo session; the server keeps the position it last heard.
  Future<void> _stop(String session, [double? position, bool paused = false]) async {
    final p = _playing.remove(session);
    if (p == null) return;
    try {
      final install = await _install();
      await server.call('/playback/${p.sid}', method: 'DELETE', body: {
        'installation_id': install.id,
        'stop_id': _uuid(),
        'sequence': ++p.sequence,
        'position': position ?? p.position,
        'is_paused': paused,
      });
    } catch (_) {}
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
    final file = _fileOf(item, version);
    await _stop(session, at / 1000);
    final install = await _install();
    final body = <String, Object?>{
      'protocol_version': 3,
      'client_features': ['playback_plan_v3', if (install.features.contains('header_authenticated_media_v1')) 'header_authenticated_media_v1'],
      'installation_id': install.id,
      'file_id': file,
      'profile_id': ?server.auth.profile,
      'playback_attempt_id': _uuid(),
      'start_position': at / 1000,
      'progress_persistence': 'server',
      'quality_preference': direct ? 'original' : _preference(quality),
      'subtitle_fidelity_preference': 'compatible',
      'allow_alternate_versions': false,
      ..._capabilities(direct, decoders, server.client.version),
      if (audio != 0) ...{'audio_track_id': 'file:$file:audio:${audio - 1}', 'audio_track_index': audio - 1},
      // Kodi picks the file's own subtitles itself; a conversion carries the chosen ones.
      if (!direct && subtitle != 0) ...{'subtitle_track_id': 'file:$file:subtitle:${subtitle - 1}', 'subtitle_track_index': subtitle - 1},
      if (!direct && quality.kbps != original) 'bandwidth_cap_kbps': quality.kbps,
    };
    final d = (await server.send('POST', '/playback/start', body: body)) as Map;
    final plan = d['playback_plan'] as Json?;
    final sid = d['session_id'] as String?;
    if (d['outcome'] != 'playable' || plan == null || sid == null) {
      final reason = (d['terminal'] as Map?)?['reason'];
      throw Exception('The server can’t play this item${reason != null ? ' ($reason)' : ''}');
    }
    _playing[session] = _Playing(sid, plan, at / 1000);
    final sub = plan['subtitle'] as Json?;
    final burnt = sub?['mode'] == 'burn_in';
    final offset = ((plan['timeline'] as Map?)?['timeline_offset_seconds'] as num?) ?? 0;
    final warnings = (plan['degradation_warnings'] as List?) ?? const [];
    return media.Stream(
      path: (plan['stream'] as Map)['url'] as String,
      offset: (offset * 1000).round(),
      burnt: burnt,
      subtitleFile: !direct && !burnt ? ((sub?['artifact'] as Map?)?['url'] as String?) : null,
      // A direct play needs a note only when it loses something.
      note: direct ? warnings.map((w) => w is String ? w : jsonEncode(w)).join('; ') : (plan['decision_reason'] as String? ?? ''),
    );
  }

  /// A file beside the video is served within the session that plays it.
  @override
  String sessionPath(String path, String session) {
    final place = subtitlePlace(path);
    final inventory = (((_playing[session]?.plan['subtitle'] as Map?)?['inventory'] as List?) ?? const []).cast<Map>();
    return inventory.where((s) => s['combined_index'] == place).firstOrNull?['url'] as String? ?? path;
  }

  @override
  Future<void> stopStream(String session) => _stop(session);

  @override
  Future<void> report({required Item item, required String session, String? entry, required PlayState state, required int time, required int duration}) async {
    final p = _playing[session];
    if (p == null) return;
    final position = (duration > 0 ? min(time, duration) : time) / 1000;
    if (state == PlayState.stopped) return _stop(session, position);
    p.position = position;
    final install = await _install();
    await server.send('POST', '/playback/${p.sid}/progress', body: {'installation_id': install.id, 'sequence': ++p.sequence, 'position': position, 'is_paused': state == PlayState.paused});
  }

  @override
  Future<void> saveTrack(Item item, int version, TrackKind kind, int id) async => choices.save(item, version, kind, id);

  @override
  Future<Thumbs?> thumbs(Item item, int version) => _Trickplay.load(server, item.id, _fileOf(item, version));

  @override
  Future<bool> ensureWatched(Item item) async {
    if (seasonOf(item.id) != null) return false;
    final j = (await server.get('/catalog/items/${item.id}')) as Map;
    if ((j['user_state'] as Map?)?['played'] == true || (j['user_data'] as Map?)?['played'] == true) return false;
    await server.send('POST', '/watched/${item.id}');
    server.cache.clear();
    return true;
  }
}

// Silo's scrub previews (trickplay): sheets of frames taken at a fixed
// interval, read left to right, top to bottom. The OSD shows a frame as one
// tile of its sheet, so the box decodes a sheet only when a frame from it
// shows. Sheet URLs are signed when the server lists them.
class _Trickplay implements Thumbs {
  _Trickplay(this._info, this._sheets);
  final Json _info;
  final Map<int, String> _sheets;

  static Future<Thumbs?> load(Server server, String item, String file) async {
    final info = (await server.get('/watch/$item/trickplay', {'file_id': file})) as Json;
    final sheets = jsonList(info['sheets']);
    int pos(String k) => (info[k] as num?)?.toInt() ?? 0;
    if (pos('thumbnail_count') <= 0 ||
        pos('interval_ms') <= 0 ||
        pos('tile_columns') <= 0 ||
        pos('tile_rows') <= 0 ||
        pos('thumbnail_width') <= 0 ||
        pos('thumbnail_height') <= 0 ||
        sheets.isEmpty) {
      return null;
    }
    return _Trickplay(info, {for (final s in sheets) (s['index'] as num).toInt(): server.url(s['url'] as String)});
  }

  @override
  Frame? frameAt(double seconds) {
    if (!seconds.isFinite) return null;
    final s = seconds < 0 ? 0.0 : seconds;
    int n(String k) => (_info[k] as num).toInt();
    final cols = n('tile_columns'), rows = n('tile_rows');
    final perSheet = cols * rows;
    final i = (s * 1000 / n('interval_ms')).floor().clamp(0, n('thumbnail_count') - 1);
    final url = _sheets[i ~/ perSheet];
    if (url == null) return null;
    final place = i % perSheet;
    return Frame(
      url: url,
      tile: (column: place % cols, row: place ~/ cols, columns: cols, width: n('thumbnail_width'), height: n('thumbnail_height')),
    );
  }
}
