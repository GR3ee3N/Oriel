// The add-on's playback state, from addon/app.py.

/// browse shows the app; osd overlays Kodi video; pip shows scaled video in a window; video hides the app.
enum Mode { browse, osd, pip, video }

/// Audio tracks in the active file, identified by Kodi index.
class AudioTrack {
  AudioTrack.fromJson(Map<String, Object?> j)
      : index = j['index'] as int,
        language = j['language'] as String? ?? '',
        name = j['name'] as String? ?? '',
        codec = j['codec'] as String? ?? '',
        channels = j['channels'] as int? ?? 0;
  final int index;
  final String language, name;

  /// FFmpeg codec name.
  final String codec;
  final int channels;
}

class SubtitleTrack {
  SubtitleTrack.fromJson(Map<String, Object?> j)
      : index = j['index'] as int,
        language = j['language'] as String? ?? '',
        name = j['name'] as String? ?? '',
        forced = j['forced'] == true,
        impaired = j['impaired'] == true;
  final int index;
  final String language, name;
  final bool forced, impaired;
}

enum PlayerState { idle, loading, playing, paused }

enum EndReason { ended, stopped, error }

/// Null represents an unknown or absent value.
class Player {
  const Player._({
    required this.state,
    required this.time,
    this.duration,
    this.session,
    this.ended,
    this.meta,
    this.audio,
    this.subtitles,
    this.audioIndex,
    this.subtitleIndex,
  });

  /// Nothing playing.
  static const idle = Player._(state: PlayerState.idle, time: 0);

  factory Player.fromJson(Map<String, Object?> j) => Player._(
        state: PlayerState.values.firstWhere((s) => s.name == j['state'], orElse: () => PlayerState.idle),
        time: (j['time'] as num?)?.toDouble() ?? 0,
        duration: (j['duration'] as num?)?.toDouble(),
        session: j['session'] as String?,
        ended: EndReason.values.where((r) => r.name == j['ended']).firstOrNull,
        meta: j['meta'] as Map<String, Object?>?,
        audio: (j['audio'] as List?)?.map((a) => AudioTrack.fromJson(a as Map<String, Object?>)).toList(),
        subtitles: (j['subtitles'] as List?)?.map((s) => SubtitleTrack.fromJson(s as Map<String, Object?>)).toList(),
        audioIndex: j['audioIndex'] as int?,
        subtitleIndex: j['subtitleIndex'] as int?,
      );

  /// This state at another position.
  Player at(double time) => Player._(
        state: state,
        time: time,
        duration: duration,
        session: session,
        ended: ended,
        meta: meta,
        audio: audio,
        subtitles: subtitles,
        audioIndex: audioIndex,
        subtitleIndex: subtitleIndex,
      );

  final PlayerState state;

  /// Position in seconds on the item timeline.
  final double time;

  /// Duration in seconds; null until supplied by the app or Kodi.
  final double? duration;
  final String? session;

  /// End reason; null until playback finishes.
  final EndReason? ended;

  /// App metadata retained for restoring the app during playback.
  final Map<String, Object?>? meta;

  /// Track lists are null until this session's file starts.
  final List<AudioTrack>? audio;
  final List<SubtitleTrack>? subtitles;
  final int? audioIndex;

  /// Active subtitle index; null when subtitles are off.
  final int? subtitleIndex;
}
