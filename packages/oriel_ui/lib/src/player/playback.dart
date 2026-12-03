// Playback on Kodi of what the server streams, from Oriel's
// player/playback.ts: what to play next, when to convert, Skip intro and Up
// next, and reports of how far playback got, which update the server's
// resume position and watched state.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../data.dart';
import '../format.dart';
import '../i18n.dart';
import '../prefs.dart';
import '../servers.dart';
import '../session.dart';
import 'chapters.dart';
import 'prompts.dart';
import 'queue.dart';
import 'tracks.dart';

class Playback {
  Playback({
    required this.id,
    required this.item,
    required this.heading,
    required this.subheading,
    required this.audio,
    required this.subtitles,
    required this.audioId,
    required this.subtitleId,
    this.intro,
    this.credits,
    required this.allCredits,
    this.entry,
    required this.chapters,
    required this.hasThumbs,
    required this.quality,
    required this.version,
  });

  final String id;
  final Item item;

  /// Show or movie title; episodes also have a code and title in [subheading].
  final String heading, subheading;
  final List<Track> audio, subtitles;
  int audioId, subtitleId;
  final Marker? intro;

  /// Up next uses the final credits marker, falling back to the first.
  final Marker? credits;

  /// Every credits marker, for the progress bar.
  final List<Marker> allCredits;

  /// The playing queue entry; null without a play queue.
  final String? entry;
  final List<ChapterMark> chapters;

  /// Scrub previews exist; fetched on the first scrub.
  final bool hasThumbs;
  Future<Thumbs?>? _previews;

  /// Bitrate limit in kbps; 0 requests the original file.
  int quality;
  bool transcoded = false;

  /// Index of the playing version in item.versions.
  final int version;
}

/// The playing item and its play queue (the loaded window only).
class PlayerStore extends ChangeNotifier {
  Playback? current;
  Queue? queue;
  bool nextCancelled = false;

  void changed() => notifyListeners();
}

final player = PlayerStore();

/// The item played last, kept after it stops, so a page can show where viewing got to.
final lastPlayed = ValueNotifier<Item?>(null);

/// The entry after the playing one, which Next, Up next and the end of the item start.
QueueEntry? nextEntry() => after(player.queue, player.current?.entry);

/// The server the playing item comes from.
Provider? _source;

// The newest request to play something: a selection, a restore or an
// automatic next entry. Deferred and async steps drop out once it is superseded.
int _requests = 0;

/// Start a new request. It also cancels a stop waiting to start an earlier one.
int _newRequest() {
  _playAfterStop = null;
  return ++_requests;
}

/// Play an item in a new play queue: an episode with the rest of its show,
/// anything else on its own. [version] picks one of the item's files.
Future<void> startPlayback(Item item, bool fromStart, int version) =>
    startQueue(ItemSource(item.id, continuous: item.kind == Kind.episode), fromStart, version: version, fallback: item.id);

/// Play a new play queue from its first entry, e.g. a shuffled collection.
/// Without one from the server, [fallback] plays on its own.
Future<void> startQueue(QueueSource from, bool fromStart, {int version = 0, String? fallback}) async {
  final request = _newRequest();
  _source = provider();
  final built = await _source!.playback.queue(from).then<({Queue queue, QueueEntry first})?>((v) => v).catchError((Object e) {
    log('playback: no play queue: $e');
    return null;
  });
  // A newer selection arrived while the queue was being made.
  if (request != _requests) return;
  final first = built?.first.item.id ?? fallback;
  if (first == null) throw StateError('nothing to play');
  // A version chosen on the detail page applies to that item only.
  await _begin(first, built?.first.entry, fromStart, first == fallback ? version : 0, built?.queue, request);
}

/// Play [entry] of the current queue, resuming where it has a saved position.
void playEntry(QueueEntry entry, [bool fromCredits = false]) {
  final request = _newRequest();
  if (bridge.state.player.state == PlayerState.idle || player.current == null) {
    _begin(entry.item.id, entry.entry, false, 0, player.queue, request).catchError(_warn('entry'));
    return;
  }
  _playAfterStop = (entry: entry, request: request);
  _stopFinished = fromCredits;
  bridge.send('stop');
}

Future<void> _begin(String id, String? entry, bool fromStart, int version, Queue? queue, int request) async {
  // A deferred start, such as one after a stop, may be superseded before it runs.
  if (request != _requests) return;
  final s = _source = provider();
  final quality = s.server.local ? prefs.qualityLocal : prefs.qualityRemote;
  final p = await _prepare(s, id, uuid(), quality, version, queue, entry, request);
  if (p == null) return;
  try {
    await _launch(fromStart ? 0 : (p.item.position ?? 0) / 1000);
  } catch (e) {
    // Clear the pending item if launch failed and nothing newer replaced it.
    if (player.current?.id == p.id) {
      player.current = null;
      player.changed();
    }
    rethrow;
  }
}

/// Load the queue's entries around [entry]: as each entry starts, for fresh
/// progress and watched state and so Up next has the one after it, and as
/// the strip nears either end of the loaded window.
void loadAround(String? entry) {
  final q = player.queue;
  final s = _source;
  if (q == null || s == null || entry == null) return;
  s.playback.around(q.id, entry).then((w) {
    final have = player.queue;
    if (have?.id != w.id) return;
    player.queue = merge(have!, w);
    player.changed();
  }).catchError(_warn('queue'));
}

/// Pick up Kodi playback started by an earlier run of the app, from the
/// note it left with the add-on, without restarting it.
Future<void> adoptPlayback(Map<String, Object?> note, String id) async {
  final item = note['id'];
  if (item is! String) return log('playback: the playing item is unknown');
  final request = _newRequest();
  final s = _source = provider();
  final queueId = note['queue'] as String?;
  final entry = note['entry'] as String?;
  final queue = queueId != null ? await s.playback.around(queueId, entry).then<Queue?>((v) => v).catchError((Object _) => null) : null;
  final p = await _prepare(s, item, id, (note['quality'] as num?)?.toInt() ?? 0, (note['version'] as num?)?.toInt() ?? 0, queue, queue != null ? entry : null, request);
  if (p == null) return;
  p.transcoded = note['transcoded'] == true;
  player.changed();
  log('playback: picked up ${p.heading} ($id)');
}

/// Prepare the playing item as [entry] of [queue]; null when [request] has
/// been superseded.
Future<Playback?> _prepare(Provider server, String itemId, String id, int quality, int version, Queue? queue, String? entry, int request) async {
  final item = await server.item(itemId);
  if (request != _requests) {
    log('playback: a newer playback replaced $itemId');
    return null;
  }
  // The first version stands in when the chosen one is gone.
  final versions = item?.versions ?? const <Version>[];
  final index = version < versions.length ? version : 0;
  if (item == null || versions.isEmpty) throw StateError('$itemId has nothing to play');
  final file = versions[index];
  final audio = audioTracks(file);
  final subtitles = subtitleTracks(file);
  final a = audio.where((x) => x.selected).firstOrNull ?? audio.firstOrNull;
  final s = subtitles.where((x) => x.selected).firstOrNull;
  final markers = item.markers ?? const <Marker>[];
  final sameQueue = queue != null && identical(queue, player.queue);
  lastPlayed.value = item;
  final credits = markers.where((m) => m.kind == MarkerKind.credits).toList();
  player
    ..nextCancelled = false
    ..queue = queue
    ..current = Playback(
      id: id,
      item: item,
      heading: item.kind == Kind.episode ? clean(item.show?.title) : clean(item.title),
      subheading: item.kind == Kind.episode ? '${episodeCode(item)} · ${clean(item.title)}' : '',
      audio: audio,
      subtitles: subtitles,
      audioId: a?.id ?? 0,
      subtitleId: s?.id ?? 0,
      intro: markers.where((m) => m.kind == MarkerKind.intro).firstOrNull,
      credits: credits.where((m) => m.isFinal).firstOrNull ?? credits.firstOrNull,
      allCredits: credits,
      entry: entry,
      chapters: chaptersFor(item, index),
      hasThumbs: file.thumbs,
      quality: quality,
      version: index,
    );
  player.changed();
  resetPrompts();
  _lastReport = (state: null, at: 0);
  // A new queue arrives with its window; moving along one refreshes it.
  if (sameQueue) loadAround(entry);
  return player.current;
}

// Keeps a launch waiting on the server from replacing a newer launch, such
// as a seek, or from starting once a newer request is under way.
int _launches = 0;

/// Start or replace Kodi playback at [at] seconds. A conversion is requested
/// when the file exceeds the bitrate limit or the box has no decoder for its video.
Future<void> _launch(double at) async {
  final p = player.current;
  final server = _source;
  if (p == null || server == null) return;
  final ours = ++_launches;
  final request = _requests;
  bool overtaken() {
    if (ours == _launches && request == _requests) return false;
    log('playback: a newer launch or request replaced the one from ${at.floor()} s');
    return true;
  }

  var q = qualityOf(p.quality);
  final file = p.item.versions?[p.version];
  final bitrate = file?.bitrate ?? double.maxFinite;
  final decodable = _decodes(file?.videoCodec);
  if (!decodable) {
    // Software decoding is too slow for 4K, so Original falls back to the
    // highest conversion bitrate without a hardware decoder.
    if (q.kbps == original) {
      q = qualities[1];
      p.quality = q.kbps;
      player.changed();
    }
    if (!p.transcoded) notice(t('player.noDecoder', {'codec': file?.videoCodec?.toUpperCase() ?? ''}));
  }
  final title = p.item.kind == Kind.episode ? '${clean(p.item.show?.title)} · ${episodeCode(p.item)} · ${clean(p.item.title)}' : clean(p.item.title);
  final s = p.subtitles.where((x) => x.id == p.subtitleId).firstOrNull;
  final direct = decodable && (q.kbps == original || bitrate <= q.kbps);
  final kodi = bridge.state.player;
  if (p.transcoded == direct && kodi.session == p.id && kodi.state != PlayerState.idle) {
    // End the old stream and report it stopped before switching playback
    // type; the server can refuse the replacement under a one-stream limit.
    await Future.wait([
      if (p.transcoded) server.playback.stopStream(p.id),
      _report(p, PlayState.stopped, kodi.time, kodi.duration),
    ]);
    _lastReport = (state: null, at: 0);
    if (overtaken()) return;
  }
  Future<Stream> stream(bool direct) => server.playback.stream(
        item: p.item,
        version: p.version,
        session: p.id,
        at: (at * 1000).round(),
        direct: direct,
        quality: q,
        decoders: hardwareDecoders(),
        audio: p.audioId,
        subtitle: p.subtitleId,
      );
  if (direct) {
    p.transcoded = false;
    player.changed();
    _tracksChecked = null;
    final got = await stream(true);
    if (got.note.isNotEmpty) log('playback: ${got.note}');
    if (player.current?.id != p.id || overtaken()) return;
    await bridge.call<Object?>('play', {
      'path': got.path,
      'session': p.id,
      'meta': {..._note(p), 'transcoded': false},
      'title': title,
      'position': at,
      'audio': p.audio.where((x) => x.id == p.audioId).firstOrNull?.kodi,
      'subtitle': s != null ? s.kodi : -1,
      'subtitleFile': s?.file != null ? server.playback.sessionPath(s!.file!, p.id) : null,
    });
    return;
  }
  late Stream got;
  try {
    got = await stream(false);
  } catch (e) {
    notice('$e');
    rethrow;
  }
  if (player.current?.id != p.id || overtaken()) return;
  log('playback: transcode from ${at.floor()} s at ${q.label}: ${got.note}');
  p.transcoded = true;
  player.changed();
  // A conversion holds only the chosen tracks, so subtitles are track 0
  // unless the server burns them in or sends them beside the video.
  await bridge.call<Object?>('play', {
    'path': got.path,
    'session': p.id,
    'meta': {..._note(p), 'transcoded': true},
    'title': title,
    'position': at.floor(),
    'streamOffset': got.offset != null ? got.offset! / 1000 : at.floor(),
    'duration': (p.item.duration ?? 0) / 1000,
    'subtitle': s != null && !got.burnt && got.subtitleFile == null ? 0 : -1,
    'subtitleFile': s != null ? got.subtitleFile : null,
  });
}

Map<String, Object?> _note(Playback p) => {
      'id': p.item.id,
      'quality': p.quality,
      'version': p.version,
      'queue': p.entry != null ? player.queue?.id : null,
      'entry': p.entry,
    };

/// Direct play for codecs the box decodes in hardware, codecs that need no
/// hardware decoder, and unknown codecs or decoders.
bool _decodes(String? codec) {
  final hw = hardwareDecoders();
  return hw == null || codec == null || !hardwareCodecs.contains(codec) || hw.contains(codec);
}

/// The session whose first subtitle choice has been matched against Kodi's tracks.
String? _tracksChecked;

/// Kodi's subtitle list, for this session's direct playback only.
List<SubtitleTrack>? _kodiSubtitles(Playback p) {
  final k = bridge.state.player;
  return !p.transcoded && k.session == p.id ? k.subtitles : null;
}

/// A conversion needs a new stream for each seek; the add-on keeps a paused
/// session paused across the new stream.
void seekTo(double seconds) {
  if (player.current?.transcoded != true) return bridge.send('seek-to', {'seconds': seconds});
  _launch(seconds).catchError(_warn('seek'));
}

/// Apply a bitrate limit in kbps at the current position; 0 requests Original.
void chooseQuality(int kbps) {
  final p = player.current;
  if (p == null || p.quality == kbps) return;
  p.quality = kbps;
  player.changed();
  _launch(bridge.state.player.time).catchError(_warn('quality'));
}

/// Scrub previews, fetched once per playback.
Future<Thumbs?> thumbs() {
  final p = player.current;
  final s = _source;
  if (p == null || !p.hasThumbs || s == null) return Future.value(null);
  return p._previews ??= s.playback.thumbs(p.item, p.version).catchError((Object _) => null);
}

void chooseAudio(Track track) {
  final p = player.current;
  final s = _source;
  if (p == null || s == null) return;
  p.audioId = track.id;
  player.changed();
  final saved = s.playback.saveTrack(p.item, p.version, TrackKind.audio, track.id);
  saved.catchError(_warn('save audio'));
  // Saved before restarting, for servers that convert with the saved track.
  if (p.transcoded) {
    saved.then((_) => _restart(p)).catchError(_warn('audio'));
  } else {
    bridge.send('audio', {'index': track.kodi});
  }
}

void chooseSubtitle(Track track) {
  final p = player.current;
  final s = _source;
  if (p == null || s == null) return;
  p.subtitleId = track.id;
  player.changed();
  final saved = s.playback.saveTrack(p.item, p.version, TrackKind.subtitle, track.id);
  saved.catchError(_warn('save subtitles'));
  if (p.transcoded) {
    saved.then((_) => _restart(p)).catchError(_warn('subtitles'));
  } else if (track.id == 0) {
    bridge.send('subtitle', {'index': -1});
  } else {
    final kodi = _kodiSubtitles(p);
    bridge.send('subtitle', {'index': (kodi != null ? kodiSubtitle(track, kodi) : null) ?? track.kodi, 'file': track.file});
  }
}

/// Restart at the current position only while [p] is still playing.
Future<void> _restart(Playback p) => player.current?.id == p.id ? _launch(bridge.state.player.time) : Future.value();

/// Start the next entry; [fromCredits] reports this one complete.
void playNextNow([bool fromCredits = false]) {
  final next = nextEntry();
  if (next != null) playEntry(next, fromCredits);
}

void Function(Object) _warn(String what) => (Object e) => log('playback: $what: $e');

/// After the final report, mark the item watched only if the server didn't count it.
Future<void> _ensureWatched(Provider s, Playback p) async {
  if (!await s.playback.ensureWatched(p.item)) return;
  log('playback: the server did not count ${p.heading}; marked it watched');
  // The reload after the stop report came before this change.
  refresh();
}

({PlayState? state, int at}) _lastReport = (state: null, at: 0);

/// The entry to start once Kodi has stopped the playing one.
({QueueEntry entry, int request})? _playAfterStop;

// A stop during final credits counts as complete; long credits can start
// before the server's watched threshold.
bool _stopFinished = false;

/// [time] and [duration] in seconds, as Kodi reports them.
Future<void> _report(Playback p, PlayState now, double time, double? duration) {
  _lastReport = (state: now, at: DateTime.now().millisecondsSinceEpoch);
  final s = _source;
  if (s == null) return Future.value();
  final total = duration != null ? (duration * 1000).round() : (p.item.duration ?? 0);
  return s.playback
      .report(item: p.item, session: p.id, entry: p.entry, state: now, time: (time * 1000).round(), duration: total)
      .catchError(_warn('timeline'));
}

PlayerState? _previousState;
bool _started = false;

/// Follow Kodi's player: report progress, start the next entry and run the
/// prompts. Call once at startup.
void startPlayer() {
  if (_started) return;
  _started = true;
  startPrompts(PromptHost(
    playing: () => player.current,
    hasNext: () => nextEntry() != null,
    cancelNext: (c) => player.nextCancelled = c,
    seekTo: seekTo,
    playNext: playNextNow,
  ));
  bridge.onState(_follow);
  player.addListener(() => _follow(bridge.state));
}

void _follow(AppState state) {
  final k = state.player;
  final p = player.current;

  // Correct the first subtitle choice once Kodi reports its track order.
  final kodi = p != null ? _kodiSubtitles(p) : null;
  if (p != null && kodi != null && _tracksChecked != p.id) {
    _tracksChecked = p.id;
    final s = p.subtitles.where((x) => x.id == p.subtitleId).firstOrNull;
    final subtitle = s != null ? kodiSubtitle(s, kodi) : null;
    if (subtitle != null && subtitle != k.subtitleIndex) {
      log("playback: subtitles are Kodi's track $subtitle, not ${k.subtitleIndex}");
      bridge.send('subtitle', {'index': subtitle});
    }
  }

  // Report state changes at once and progress every 10 s.
  if (p != null && k.session == p.id && (k.state == PlayerState.playing || k.state == PlayerState.paused)) {
    final now = k.state == PlayerState.playing ? PlayState.playing : PlayState.paused;
    if (now != _lastReport.state || DateTime.now().millisecondsSinceEpoch - _lastReport.at >= 10000) {
      _report(p, now, k.time, k.duration);
    }
  }

  // Report the final position, then start the next queue entry.
  final before = _previousState;
  _previousState = k.state;
  if (k.state == PlayerState.idle && before != null && before != PlayerState.idle && p != null && k.session == p.id) {
    _stopped(k, p);
  }

  updatePrompts(state);
}

void _stopped(Player k, Playback p) {
  final ended = k.ended == EndReason.ended;
  if (k.ended == EndReason.error) notice(t('player.failed'));
  final finished = ended || _stopFinished;
  _stopFinished = false;
  final end = finished ? (k.duration ?? k.time) : k.time;
  // Reload watch state and progress once the server has the final position.
  final s = _source;
  _report(p, PlayState.stopped, end, k.duration).then((_) {
    refresh();
    if (finished && s != null) return _ensureWatched(s, p);
  }).catchError(_warn('watched'));
  hidePrompt();
  // Conversions are cleaned up once Kodi lets go of the stream; a late
  // reconnect would otherwise start the stopped conversion again.
  final stopped = p.transcoded && s != null
      ? Future<void>.delayed(const Duration(seconds: 2)).then((_) => s.playback.stopStream(p.id))
      : Future<void>.value();
  final queued = _playAfterStop;
  _playAfterStop = null;
  final auto = queued == null && ended && !player.nextCancelled ? nextEntry() : null;
  final next = queued ?? (auto != null ? (entry: auto, request: _newRequest()) : null);
  // The queue lives with playback: it ends when nothing follows.
  player.current = null;
  if (next == null) player.queue = null;
  player.changed();
  if (next != null) {
    stopped.then((_) => _begin(next.entry.item.id, next.entry.entry, false, 0, player.queue, next.request)).catchError(_warn('next entry'));
  }
}
