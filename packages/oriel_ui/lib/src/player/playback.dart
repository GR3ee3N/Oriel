// Playback on Kodi of what the server streams: what to play next, when to
// convert, Skip intro and Up next, and reports of how far playback got, which
// update the server's resume position and watched state.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../data.dart';
import '../format.dart';
import '../i18n.dart';
import '../prefs.dart';
import '../session.dart';
import 'chapters.dart';
import 'queue.dart';
import 'tracks.dart';

enum Prompt { intro, next }

/// Automatic intro skip delay in seconds; pausing also pauses the countdown.
const introAfter = 5;

// Unless Skip credits is Off, Up next shows in the final credits, or
// _nextBeforeEnd s before the end without a credits marker. The next entry
// follows the end; Back on Up next cancels that. With Skip credits set to
// Automatically, Up next counts down nextAfter s of playback in the credits,
// then starts the next entry.
/// Automatic Up next delay in seconds during credits; pausing also pauses it.
const nextAfter = 10;
const _nextBeforeEnd = 30;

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
    this.transcoded = false,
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
  bool transcoded;

  /// Index of the playing version in item.versions.
  final int version;
}

/// A countdown counted on the clock while playing, so seeks don't stretch or
/// cut it and pausing stops it. Kodi's position only moves in whole seconds.
class _Countdown {
  _Countdown({required this.counting, required this.changed, required this.stopped, required this.end});
  final bool Function() counting;
  final void Function(int left) changed;
  final void Function() stopped;

  /// Runs when the time is up; returns whether the countdown is over.
  final bool Function() end;

  int? left;
  Stopwatch? _since;
  Timer? _timer;
  (bool, bool)? _was;

  void set(int? ms) {
    _timer?.cancel();
    _timer = null;
    left = ms;
    _since = null;
  }

  void _runDown() {
    final s = _since;
    if (left == null || s == null) return;
    left = (left! - s.elapsedMilliseconds).clamp(0, 1 << 30);
    s.reset();
  }

  /// Rerun when counting or playing changes.
  void update(bool playing) {
    final now = (counting(), playing);
    if (now == _was) return;
    _was = now;
    _runDown();
    _timer?.cancel();
    _timer = null;
    _since = null;
    if (!now.$1) return stopped();
    final rem = left;
    if (rem == null) return stopped();
    changed(rem);
    if (!playing) return;
    if (rem == 0) {
      end();
      return;
    }
    _since = Stopwatch()..start();
    _arm();
  }

  void _arm() {
    final rem = left;
    if (rem == null || rem == 0) return;
    final step = rem % 1000;
    final wait = step == 0 ? 1000 : step;
    _timer = Timer(Duration(milliseconds: wait), () {
      _runDown();
      final nowLeft = left;
      if (nowLeft == null) return;
      changed(nowLeft);
      if (nowLeft == 0) {
        end();
        return;
      }
      _arm();
    });
  }

  /// A new countdown restarts the watch on the next update.
  void restart() => _was = null;

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _since = null;
    _was = null;
  }
}

/// Coordinates Kodi playback, play queues, progress reporting, and Skip intro /
/// Up next prompts.
class PlayerController extends ChangeNotifier {
  PlayerController() {
    _intro = _Countdown(
      counting: () => prompt.value == Prompt.intro && _intro.left != null,
      changed: (left) => introIn.value = (left / 1000).ceil(),
      stopped: () => introIn.value = null,
      // Check the marker again before skipping; a seek can have moved past it.
      end: () {
        final p = _current;
        if (p == null || !_duringIntro(p, _state.player.time * 1000)) return false;
        _intro.set(null);
        log('playback: skipping the intro');
        acceptPrompt();
        return true;
      },
    );
    _next = _Countdown(
      counting: () => prompt.value == Prompt.next && _nextOnCredits,
      changed: (left) => nextIn.value = (left / 1000).ceil(),
      stopped: () {
        if (prompt.value == Prompt.next) return;
        nextIn.value = null;
        nextShare.value = null;
      },
      end: () {
        if (_nextStarted) return false;
        _nextStarted = true;
        dismissPrompt();
        playNextNow(true);
        return true;
      },
    );
  }

  Playback? _current;
  Queue? _queue;
  bool _nextCancelled = false;

  /// The server the playing item comes from.
  Provider? _source;

  // The newest request to play something: a selection, a restore or an
  // automatic next entry. Deferred and async steps drop out once it is superseded.
  int _requests = 0;

  // Keeps a launch waiting on the server from replacing a newer launch, such
  // as a seek, or from starting once a newer request is under way.
  int _launches = 0;

  /// The session whose first subtitle choice has been matched against Kodi's tracks.
  String? _tracksChecked;

  final _clock = Stopwatch()..start();
  ({PlayState? state, int at}) _lastReport = (state: null, at: 0);

  /// The entry to start once Kodi has stopped the playing one.
  ({QueueEntry entry, int request})? _playAfterStop;

  // A stop during final credits counts as complete; long credits can start
  // before the server's watched threshold.
  bool _stopFinished = false;

  PlayerState? _previousState;
  AppState _state = bridge.state;
  bool _attached = false;

  final _dismissed = <Prompt>{};
  // A credits countdown starts the next entry before this one ends.
  bool _nextOnCredits = false;
  bool _nextStarted = false;
  late final _Countdown _intro;
  late final _Countdown _next;

  Playback? get current => _current;
  Queue? get queue => _queue;

  /// The item played last, kept after it stops, so a page can show where viewing got to.
  final lastPlayed = ValueNotifier<Item?>(null);

  /// The prompt playback shows without a key press.
  final prompt = ValueNotifier<Prompt?>(null);

  /// Remaining intro countdown in seconds; null when inactive.
  final introIn = ValueNotifier<int?>(null);

  /// Seconds until the next entry starts, and the share of the countdown left
  /// (0–1) when counting Kodi's position; null while Up next isn't showing.
  final nextIn = ValueNotifier<int?>(null);
  final nextShare = ValueNotifier<double?>(null);

  /// True when the Up next countdown runs on the clock (credits) rather than
  /// with Kodi's position.
  final nextTimed = ValueNotifier(false);

  /// The entry after the playing one, which Next, Up next and the end of the item start.
  QueueEntry? get nextEntry => after(_queue, _current?.entry);

  /// Follow Kodi's player: report progress, start the next entry and run the
  /// prompts. Call once at startup.
  void attach() {
    if (_attached) return;
    _attached = true;
    bridge.onState(handleState);
  }

  /// Start a new request. It also cancels a stop waiting to start an earlier one.
  int _newRequest() {
    _playAfterStop = null;
    return ++_requests;
  }

  /// Play an item in a new play queue: an episode with the rest of its show,
  /// anything else on its own. [version] picks one of the item's files.
  Future<void> start(Item item, bool fromStart, int version) =>
      startQueue(ItemSource(item.id, continuous: item.kind == Kind.episode), fromStart, version: version, fallback: item.id);

  /// Play a new play queue from its first entry, e.g. a shuffled collection.
  /// Without one from the server, [fallback] plays on its own.
  Future<void> startQueue(QueueSource from, bool fromStart, {int version = 0, String? fallback}) async {
    final request = _newRequest();
    final server = _source = session.provider;
    final built = await server.playback.queue(from).then<({Queue queue, QueueEntry first})?>((v) => v).catchError((Object e) {
      log('playback: no play queue: $e');
      return null;
    });
    // A newer selection arrived while the queue was being made.
    if (request != _requests) return;
    final first = built?.first.item.id ?? fallback;
    if (first == null) throw StateError('nothing to play');
    // A version chosen on the detail page applies to that item only.
    await _begin(server, first, built?.first.entry, fromStart, first == fallback ? version : 0, built?.queue, request);
  }

  /// Play [entry] of the current queue, resuming where it has a saved position.
  void playEntry(QueueEntry entry, [bool fromCredits = false]) {
    final request = _newRequest();
    if (bridge.state.player.state == PlayerState.idle || _current == null) {
      final server = _source ?? (session.hasProvider ? session.provider : null);
      if (server == null) return;
      _begin(server, entry.item.id, entry.entry, false, 0, _queue, request).catchError(_warn('entry'));
      return;
    }
    _playAfterStop = (entry: entry, request: request);
    _stopFinished = fromCredits;
    bridge.send('stop');
  }

  Future<void> _begin(Provider server, String id, String? entry, bool fromStart, int version, Queue? queue, int request) async {
    // A deferred start, such as one after a stop, may be superseded before it runs.
    if (request != _requests) return;
    _source = server;
    final quality = server.server.local ? prefs.qualityLocal : prefs.qualityRemote;
    final p = await _prepare(server, id, uuid(), quality, version, queue, entry, request);
    if (p == null) return;
    try {
      await _launch(fromStart ? 0 : (p.item.position ?? 0) / 1000);
    } catch (e) {
      // Clear the pending item if launch failed and nothing newer replaced it.
      if (_current?.id == p.id) {
        _current = null;
        notifyListeners();
      }
      rethrow;
    }
  }

  /// Load the queue's entries around [entry]: as each entry starts, for fresh
  /// progress and watched state and so Up next has the one after it, and as
  /// the strip nears either end of the loaded window.
  void loadAround(String? entry) {
    final q = _queue;
    final s = _source;
    if (q == null || s == null || entry == null) return;
    s.playback.around(q.id, entry).then((w) {
      final have = _queue;
      if (have?.id != w.id) return;
      _queue = merge(have!, w);
      notifyListeners();
      _updatePrompts(_state);
    }).catchError(_warn('queue'));
  }

  /// Pick up Kodi playback started by an earlier run of the app, from the
  /// note it left with the add-on, without restarting it.
  Future<void> adopt(Map<String, Object?> note, String id) async {
    final item = note['id'];
    if (item is! String) return log('playback: the playing item is unknown');
    final request = _newRequest();
    final s = _source = session.provider;
    final queueId = note['queue'] as String?;
    final entry = note['entry'] as String?;
    final queue = queueId != null
        ? await s.playback.around(queueId, entry).then<Queue?>((v) => v).catchError((Object e) {
            debug('playback: adopt queue: $e');
            return null;
          })
        : null;
    final p = await _prepare(
      s,
      item,
      id,
      (note['quality'] as num?)?.toInt() ?? 0,
      (note['version'] as num?)?.toInt() ?? 0,
      queue,
      queue != null ? entry : null,
      request,
      transcoded: note['transcoded'] == true,
    );
    if (p == null) return;
    log('playback: picked up ${p.heading} ($id)');
  }

  /// Prepare the playing item as [entry] of [queue]; null when [request] has
  /// been superseded.
  Future<Playback?> _prepare(
    Provider server,
    String itemId,
    String id,
    int quality,
    int version,
    Queue? queue,
    String? entry,
    int request, {
    bool transcoded = false,
  }) async {
    final item = (await server.item(itemId))?.withVersionProgress(version);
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
    final sameQueue = queue != null && identical(queue, _queue);
    lastPlayed.value = item;
    final credits = markers.where((m) => m.kind == MarkerKind.credits).toList();
    _nextCancelled = false;
    _queue = queue;
    _current = Playback(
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
      transcoded: transcoded,
    );
    _resetPrompts();
    _lastReport = (state: null, at: 0);
    notifyListeners();
    handleState(bridge.state);
    // A new queue arrives with its window; moving along one refreshes it.
    if (sameQueue) loadAround(entry);
    return _current;
  }

  /// Start or replace Kodi playback at [at] seconds. A conversion is requested
  /// when the file exceeds the bitrate limit or the box has no decoder for its video.
  Future<void> _launch(double at) async {
    final p = _current;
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
        notifyListeners();
      }
      if (!p.transcoded) notice(t('player.noDecoder', {'codec': file?.videoCodec?.toUpperCase() ?? ''}));
    }
    final title = p.item.kind == Kind.episode ? '${clean(p.item.show?.title)} · ${episodeCode(p.item)} · ${clean(p.item.title)}' : clean(p.item.title);
    final s = p.subtitles.where((x) => x.id == p.subtitleId).firstOrNull;
    final direct = decodable && (q.kbps == original || bitrate <= q.kbps);
    log('playback: ${direct ? "direct" : "transcode"} '
        'at ${at.floor()} s (${file?.container ?? "?"}/${file?.videoCodec ?? "?"}/${file?.sound?.codec ?? "?"}, '
        'quality ${q.label}, decodable $decodable)');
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
    Future<MediaStream> stream(bool direct) => server.playback.stream(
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
      _tracksChecked = null;
      final got = await stream(true);
      if (got.note.isNotEmpty) log('playback: ${got.note}');
      if (_current?.id != p.id || overtaken()) return;
      p.transcoded = false;
      notifyListeners();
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
    late MediaStream got;
    try {
      got = await stream(false);
    } catch (e) {
      notice('$e');
      rethrow;
    }
    if (_current?.id != p.id || overtaken()) return;
    log('playback: transcode from ${at.floor()} s at ${q.label}: ${got.note}');
    p.transcoded = true;
    notifyListeners();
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
        'queue': p.entry != null ? _queue?.id : null,
        'entry': p.entry,
      };

  /// Direct play for codecs the box decodes in hardware, codecs that need no
  /// hardware decoder, and unknown codecs or decoders.
  bool _decodes(String? codec) {
    final hw = hardwareDecoders();
    return hw == null || codec == null || !hardwareCodecs.contains(codec) || hw.contains(codec);
  }

  /// Kodi's subtitle list, for this session's direct playback only.
  List<SubtitleTrack>? _kodiSubtitles(Playback p) {
    final k = _state.player;
    return !p.transcoded && k.session == p.id ? k.subtitles : null;
  }

  /// A conversion needs a new stream for each seek; the add-on keeps a paused
  /// session paused across the new stream.
  void seekTo(double seconds) {
    if (_current?.transcoded != true) return bridge.send('seek-to', {'seconds': seconds});
    _launch(seconds).catchError(_warn('seek'));
  }

  /// Apply a bitrate limit in kbps at the current position; 0 requests Original.
  void chooseQuality(int kbps) {
    final p = _current;
    if (p == null || p.quality == kbps) return;
    p.quality = kbps;
    notifyListeners();
    _launch(bridge.state.player.time).catchError(_warn('quality'));
  }

  /// Scrub previews, fetched once per playback (retried after errors).
  Future<Thumbs?> thumbs() {
    final p = _current;
    final s = _source;
    if (p == null || !p.hasThumbs || s == null) return Future.value(null);
    final existing = p._previews;
    if (existing != null) return existing;
    late final Future<Thumbs?> pending;
    pending = s.playback.thumbs(p.item, p.version).catchError((Object e) {
      log('playback: thumbs: $e');
      if (identical(p._previews, pending)) p._previews = null;
      return null;
    });
    return p._previews = pending;
  }

  void chooseAudio(Track track) {
    final p = _current;
    final s = _source;
    if (p == null || s == null) return;
    final prev = p.audioId;
    p.audioId = track.id;
    notifyListeners();
    final saved = s.playback.saveTrack(p.item, p.version, TrackKind.audio, track.id);
    // Saved before restarting, for servers that convert with the saved track.
    if (p.transcoded) {
      saved.then(
        (_) => _restart(p).catchError(_warn('audio')),
        onError: (Object e) {
          log('playback: save audio: $e');
          if (_current?.id == p.id && p.audioId == track.id) {
            p.audioId = prev;
            notifyListeners();
          }
        },
      );
    } else {
      saved.catchError(_warn('save audio'));
      bridge.send('audio', {'index': track.kodi});
    }
  }

  void chooseSubtitle(Track track) {
    final p = _current;
    final s = _source;
    if (p == null || s == null) return;
    final prev = p.subtitleId;
    p.subtitleId = track.id;
    notifyListeners();
    final saved = s.playback.saveTrack(p.item, p.version, TrackKind.subtitle, track.id);
    if (p.transcoded) {
      saved.then(
        (_) => _restart(p).catchError(_warn('subtitles')),
        onError: (Object e) {
          log('playback: save subtitles: $e');
          if (_current?.id == p.id && p.subtitleId == track.id) {
            p.subtitleId = prev;
            notifyListeners();
          }
        },
      );
    } else if (track.id == 0) {
      saved.catchError(_warn('save subtitles'));
      bridge.send('subtitle', {'index': -1});
    } else {
      saved.catchError(_warn('save subtitles'));
      final kodi = _kodiSubtitles(p);
      bridge.send('subtitle', {
        'index': (kodi != null ? kodiSubtitle(track, kodi) : null) ?? track.kodi,
        'file': track.file != null ? s.playback.sessionPath(track.file!, p.id) : null,
      });
    }
  }

  /// Restart at the current position only while [p] is still playing.
  Future<void> _restart(Playback p) => _current?.id == p.id ? _launch(bridge.state.player.time) : Future.value();

  /// Start the next entry; [fromCredits] reports this one complete.
  void playNextNow([bool fromCredits = false]) {
    final next = nextEntry;
    if (next != null) playEntry(next, fromCredits);
  }

  void Function(Object) _warn(String what) => (Object e) => log('playback: $what: $e');

  /// After the final report, mark the item watched only if the server didn't count it.
  Future<void> _ensureWatched(Provider s, Playback p) async {
    if (!await s.playback.ensureWatched(p.item, p.version)) return;
    log('playback: the server did not count ${p.heading}; marked it watched');
    // The reload after the stop report came before this change.
    refresh();
  }

  /// [time] and [duration] in seconds, as Kodi reports them.
  Future<void> _report(Playback p, PlayState now, double time, double? duration) {
    _lastReport = (state: now, at: _clock.elapsedMilliseconds);
    final s = _source;
    if (s == null) return Future.value();
    final total = duration != null ? (duration * 1000).round() : (p.item.duration ?? 0);
    return s.playback
        .report(item: p.item, session: p.id, entry: p.entry, state: now, time: (time * 1000).round(), duration: total)
        .catchError(_warn('timeline'));
  }

  /// React to a Kodi state update: sync tracks, report timeline, advance on
  /// stop, and update Skip intro / Up next prompts.
  void handleState(AppState state) {
    _state = state;
    final k = state.player;
    final p = _current;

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
      if (now != _lastReport.state || _clock.elapsedMilliseconds - _lastReport.at >= 10000) {
        _report(p, now, k.time, k.duration);
      }
    }

    // Report the final position, then start the next queue entry.
    final before = _previousState;
    _previousState = k.state;
    if (k.state == PlayerState.idle && before != null && before != PlayerState.idle && p != null && k.session == p.id) {
      _stopped(k, p);
    }

    _updatePrompts(state);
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
    _hidePrompt();
    // Conversions are cleaned up once Kodi lets go of the stream; a late
    // reconnect would otherwise start the stopped conversion again.
    final stopped = p.transcoded && s != null
        ? Future<void>.delayed(const Duration(seconds: 2)).then((_) => s.playback.stopStream(p.id)).catchError(_warn('stop stream'))
        : Future<void>.value();
    final queued = _playAfterStop;
    _playAfterStop = null;
    final auto = queued == null && ended && !_nextCancelled ? nextEntry : null;
    final next = queued ?? (auto != null ? (entry: auto, request: _newRequest()) : null);
    // The queue lives with playback: it ends when nothing follows.
    _current = null;
    if (next == null) _queue = null;
    notifyListeners();
    if (next != null && s != null) {
      stopped.then((_) => _begin(s, next.entry.item.id, next.entry.entry, false, 0, _queue, next.request)).catchError(_warn('next entry'));
    }
  }

  bool _duringIntro(Playback p, double t) => p.intro != null && t >= p.intro!.start && t < p.intro!.end - 3000;

  void _setPrompt(Prompt? value) {
    prompt.value = value;
    if (value == null) {
      _intro.update(false);
      _next.update(false);
      nextTimed.value = false;
    }
  }

  /// Forget what the last item's prompts were doing, for a new item.
  void _resetPrompts() {
    _dismissed.clear();
    _setPrompt(null);
  }

  /// Remove the prompt without dismissing it.
  void _hidePrompt() => _setPrompt(null);

  /// Accept the active prompt: skip the intro or start the next queue entry.
  void acceptPrompt() {
    final p = _current;
    final which = prompt.value;
    if (p == null || which == null) return;
    dismissPrompt();
    if (which == Prompt.intro && p.intro != null) seekTo(p.intro!.end / 1000);
    if (which == Prompt.next) playNextNow(true);
  }

  /// Dismiss the prompt and cancel its countdown; Up next also cancels autoplay.
  void dismissPrompt() {
    final which = prompt.value;
    if (which == null) return;
    _dismissed.add(which);
    if (which == Prompt.next) _nextCancelled = true;
    _setPrompt(null);
  }

  void _updatePrompts(AppState state) {
    final k = state.player;
    final p = _current;
    final t = k.time * 1000;
    if (p != null && k.session == p.id && k.state != PlayerState.idle && k.state != PlayerState.loading) {
      final credits = p.credits;
      final inIntro = _duringIntro(p, t);
      final duration = k.duration;
      final creditsAt = credits?.start.toDouble() ?? (duration == null ? double.infinity : (duration - _nextBeforeEnd) * 1000);
      final inCredits = duration != null && t >= creditsAt;
      // Leaving the intro or the credits clears Back on its prompt, so seeking
      // back shows it again; for Up next that brings the autoplay back too.
      if (!inIntro) _dismissed.remove(Prompt.intro);
      if (!inCredits && _dismissed.remove(Prompt.next)) _nextCancelled = false;
      final want = inIntro && !_dismissed.contains(Prompt.intro)
          ? Prompt.intro
          : inCredits && nextEntry != null && !_dismissed.contains(Prompt.next) && prefs.skipCredits != CreditsMode.off
              ? Prompt.next
              : null;
      if (want != prompt.value) {
        if (want == Prompt.intro) {
          _intro.set(prefs.autoSkipIntro ? introAfter * 1000 : null);
          _intro.restart();
        }
        if (want == Prompt.next) {
          _nextOnCredits = credits != null && prefs.skipCredits == CreditsMode.auto;
          nextTimed.value = _nextOnCredits;
          if (_nextOnCredits) nextShare.value = null;
          _next.set(_nextOnCredits ? nextAfter * 1000 : null);
          _next.restart();
          _nextStarted = false;
        }
        prompt.value = want;
        if (want != null && state.mode == Mode.video) bridge.send('osd-on');
      }
    }

    final playing = k.state == PlayerState.playing;
    _intro.update(playing);

    // Up next in the credits counts playback on the clock, as Skip intro does.
    // Without a credits marker it counts Kodi's position to the end, where the
    // next entry follows. Manually shows no countdown.
    _next.update(playing);
    final duration = k.duration;
    if (prompt.value == Prompt.next && !_nextOnCredits) {
      final left = prefs.skipCredits == CreditsMode.auto && duration != null ? (duration - k.time).clamp(0, double.infinity) : null;
      nextIn.value = left?.ceil();
      nextShare.value = left == null ? null : (left / _nextBeforeEnd).clamp(0, 1).toDouble();
    }
  }

  /// Seed current playback & queue directly in tests without starting Kodi.
  void setForTest({Playback? current, Queue? queue, Provider? source}) {
    _current = current;
    _queue = queue;
    if (source != null) _source = source;
    _nextCancelled = false;
    _previousState = null;
    _resetPrompts();
    notifyListeners();
  }

  @override
  void dispose() {
    _intro.cancel();
    _next.cancel();
    lastPlayed.dispose();
    prompt.dispose();
    introIn.dispose();
    nextIn.dispose();
    nextShare.dispose();
    nextTimed.dispose();
    super.dispose();
  }
}

final player = PlayerController();
