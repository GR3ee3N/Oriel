// What screens ask a media server for. Each server's adapter implements
// Provider.

import 'dart:typed_data';

import 'choices.dart' show TrackKind;
import 'model.dart';
import 'quality.dart';

/// A value that tells listeners when it changes. Plain Dart, so backends
/// don't need Flutter; the interface wraps it.
class Signal<T> {
  Signal(this._value);
  T _value;
  final _listeners = <void Function()>[];

  T get value => _value;
  set value(T v) {
    _value = v;
    for (final l in List.of(_listeners)) {
      l();
    }
  }

  void addListener(void Function() l) => _listeners.add(l);
  void removeListener(void Function() l) => _listeners.remove(l);
}

class ServerInfo {
  const ServerInfo({required this.id, required this.name, required this.local, required this.address});
  final String id;
  final String name;

  /// Picks the local playback quality.
  final bool local;

  /// Shown in Settings.
  final String address;
}

/// Where Kodi fetches media, and the headers the proxy adds to authorise it.
class MediaSource {
  MediaSource(this.base, this.headers);
  final String base;
  Map<String, String> headers;

  /// Set by the session while Kodi uses this source.
  Future<void> Function(MediaSource)? sendToProxy;

  Future<void> updateHeaders(Map<String, String> next) async {
    headers = next;
    await sendToProxy?.call(this);
  }
}

/// What a server supports beyond the Provider's calls. Screens leave out
/// what it lacks.
class Features {
  const Features({
    required this.hdrFilter,
    required this.savedTracks,
    this.collections = false,
    this.contentRatingFilter = true,
  });

  /// Titles can be filtered by HDR.
  final bool hdrFilter;

  /// Track choices are saved on the server, for every client that plays the title.
  final bool savedTracks;

  /// Libraries list their own collections (false when collections span libraries).
  final bool collections;

  /// Titles can be filtered by content rating.
  final bool contentRatingFilter;
}

abstract interface class Provider {
  ServerInfo get server;
  MediaSource mediaSource();
  Features get features;

  /// Movie and show libraries.
  Future<List<Library>> libraries();

  /// Drop cached replies, so screens reload watch state and progress.
  void invalidate();

  /// The profile's home rows, such as Continue Watching and Recently Added.
  Future<List<MediaRow>> home();

  /// Recommendation rows for one library, such as Top Unwatched.
  Future<List<MediaRow>> libraryRows(String library);

  /// An empty [library] means the whole server, for a person's titles when
  /// items don't name their library.
  Future<Paged<Item>> titles(String library, TitleQuery q, [PageRange? page]);

  /// Values a field can be filtered by, in the server's order.
  Future<List<Choice>> filterValues(String library, FilterField field);

  /// Title counts by first character, for titles sorted by title.
  Future<List<({String key, int size})>> letters(String library, TitleQuery q);

  /// A library's own collections, in the server's order; empty when
  /// [Features.collections] is false.
  Future<Paged<Item>> collections(String library, [PageRange? page]);
  Future<Paged<Item>> collection(String id, [PageRange? page]);
  Future<Paged<Item>> playlists([PageRange? page]);
  Future<Paged<Item>> playlist(String id, [PageRange? page]);

  /// Full details: versions with their tracks, markers, chapters, extras,
  /// and a show's next episode.
  Future<Item?> item(String id);

  /// Seasons of a show, episodes of a season.
  Future<List<Item>> children(String id);

  /// Rows of titles like this one.
  Future<List<MediaRow>> related(String id);
  Future<List<MediaRow>> search(String text);
  Future<void> setWatched(String id, bool watched);

  /// A server image at w×h pixels, or null when none can be produced. [blur]
  /// hides spoilers; [logo] fits a title logo inside the size and keeps its
  /// transparency.
  ImageSource? image(ArtRef ref, int w, int h, {bool blur = false, bool logo = false});
  PlaybackBackend get playback;
  Watchlist? get watchlist;
}

/// What a play queue starts from.
sealed class QueueSource {
  const QueueSource();
}

/// One item; with [continuous], an episode and the rest of its show.
class ItemSource extends QueueSource {
  const ItemSource(this.item, {this.continuous = false});
  final String item;
  final bool continuous;
}

class CollectionSource extends QueueSource {
  const CollectionSource(this.collection, {this.shuffle = false});
  final String collection;
  final bool shuffle;
}

class PlaylistSource extends QueueSource {
  const PlaylistSource(this.playlist, {this.shuffle = false});
  final String playlist;
  final bool shuffle;
}

/// The order of what plays, kept by the server. Each entry has its own id,
/// so a title can appear twice. A reply holds a window of entries around one
/// of them; [start] is the first loaded entry's position in the whole queue.
class Queue {
  const Queue({required this.id, required this.total, required this.shuffled, required this.start, required this.entries});
  final String id;
  final int total;
  final bool shuffled;
  final int start;
  final List<QueueEntry> entries;
}

class QueueEntry {
  const QueueEntry(this.entry, this.item);
  final String entry;
  final Item item;
}

/// A stream for Kodi to play: a server path, which the proxy authorises.
class MediaStream {
  const MediaStream({required this.path, required this.burnt, required this.note, this.offset, this.subtitleFile});
  final String path;

  /// Where the stream starts on the title's timeline, when the server says.
  final int? offset;

  /// The selected subtitles are burnt into the video.
  final bool burnt;

  /// A server path of the selected subtitles beside a conversion.
  final String? subtitleFile;

  /// The server's decision, for the log; blank when it has nothing to say.
  final String note;
}

typedef TileRect = ({int column, int row, int columns, int width, int height});

/// A scrub preview: an encoded JPEG from a BIF file, or one tile of a trickplay sheet.
sealed class Frame {
  const Frame();
}

/// An encoded preview image already in memory (such as a BIF frame).
class BytesFrame extends Frame {
  const BytesFrame(this.bytes);
  final Uint8List bytes;
}

/// One tile from a server-hosted trickplay sprite sheet.
class TileFrame extends Frame {
  const TileFrame({required this.url, this.headers, required this.tile});
  final String url;
  final Map<String, String>? headers;
  final TileRect tile;
}

/// Scrub previews of one version.
abstract interface class Thumbs {
  /// The last frame at or before [seconds].
  Frame? frameAt(double seconds);
}

enum PlayState { playing, paused, stopped }

/// Seeks and track changes can finish out of order. Only the latest reply
/// for a player session may change which stream receives progress reports.
class StreamRequests {
  final _pending = <String, Future<Object?>>{};

  Future<({T value, bool latest})> resolve<T>(String session, Future<T> request) async {
    _pending[session] = request;
    try {
      final value = await request;
      return (value: value, latest: identical(_pending[session], request));
    } finally {
      if (identical(_pending[session], request)) _pending.remove(session);
    }
  }

  void cancel(String session) => _pending.remove(session);
}

/// How the player talks to the server. Times are milliseconds; `session`
/// names one playback, and `version` indexes `item.versions`.
abstract interface class PlaybackBackend {
  Future<({Queue queue, QueueEntry first})> queue(QueueSource source);
  Future<Queue> around(String queue, [String? entry]);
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
  });
  String sessionPath(String path, String session);
  Future<void> stopStream(String session);
  Future<void> report({required Item item, required String session, String? entry, required PlayState state, required int time, required int duration});
  Future<void> saveTrack(Item item, int version, TrackKind kind, int id);
  Future<Thumbs?> thumbs(Item item, int version);
  Future<bool> ensureWatched(Item item, [int version = 0]);
}

/// Titles the profile wants to watch, kept by the server or account service.
abstract interface class Watchlist {
  /// Service name shown when the Watchlist cannot be reached.
  String get service;

  /// Changes with the list.
  Signal<int> get version;
  Future<List<Item>> items();
  Future<Map<String, Item>> copies(List<String> guids);
  bool accepts(String? guid);
  Future<bool> has(String? guid);
  Future<void> set(String guid, bool on);
  Future<Item?> details(String guid);
}
