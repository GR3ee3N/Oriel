// Titles, versions and tracks as the interface uses them, whichever media
// server they come from. Each server's adapter converts its replies into
// these types. Times are milliseconds; ids are the server's own, as strings.

import 'dart:typed_data';

enum Kind { movie, show, season, episode, collection, playlist, clip, other }

/// A server-specific artwork reference, optionally carrying a ThumbHash blur.
class ArtRef {
  const ArtRef(this.path, {this.hash});
  final String path;
  final String? hash;

  @override
  bool operator ==(Object other) => other is ArtRef && other.path == path && other.hash == hash;

  @override
  int get hashCode => Object.hash(path, hash);
}

/// Where a server image comes from: a network URL with optional auth headers,
/// or raw RGBA pixels decoded locally (such as a ThumbHash blur).
sealed class ImageSource {
  const ImageSource();
  String get cacheKey;
}

class UrlImage extends ImageSource {
  const UrlImage(this.url, {this.headers, this.blur = false});
  final String url;
  final Map<String, String>? headers;

  /// Blur locally when the server cannot supply a blurred image or hash.
  final bool blur;

  @override
  String get cacheKey {
    final h = headers;
    final base = h == null || h.isEmpty ? url : '$url#${_headersDigest(h)}';
    return blur ? '$base#blur' : base;
  }

  @override
  bool operator ==(Object other) => other is UrlImage && other.url == url && other.blur == blur && _headersEqual(headers, other.headers);

  @override
  int get hashCode => Object.hash(url, blur, _headersHash(headers));
}

bool _headersEqual(Map<String, String>? a, Map<String, String>? b) {
  final aEmpty = a == null || a.isEmpty;
  final bEmpty = b == null || b.isEmpty;
  if (aEmpty && bEmpty) return true;
  if (aEmpty != bEmpty || a!.length != b!.length) return false;
  for (final e in a.entries) {
    if (b[e.key] != e.value) return false;
  }
  return true;
}

int _headersHash(Map<String, String>? h) {
  if (h == null || h.isEmpty) return 0;
  final keys = h.keys.toList()..sort();
  return Object.hashAll([for (final k in keys) Object.hash(k, h[k])]);
}

String _headersDigest(Map<String, String> h) {
  final keys = h.keys.toList()..sort();
  var h1 = 0x811c9dc5;
  var h2 = 0x9e3779b9;
  void feed(String s) {
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      h1 = ((h1 ^ c) * 0x01000193) & 0xffffffff;
      h2 = ((h2 ^ (c + i)) * 0x85ebca6b) & 0xffffffff;
    }
    h1 = ((h1 ^ 0xff) * 0x01000193) & 0xffffffff;
    h2 = ((h2 ^ 0xff) * 0x85ebca6b) & 0xffffffff;
  }

  for (final k in keys) {
    feed(k);
    feed(h[k]!);
  }
  return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
}

typedef DecodedRgba = ({int width, int height, Uint8List rgba});

class RgbaImage extends ImageSource {
  const RgbaImage(this.key, this.width, this.height, this.rgba);
  final String key;
  final int width, height;
  final Uint8List rgba;

  @override
  String get cacheKey => 'rgba:$key';

  @override
  bool operator ==(Object other) => other is RgbaImage && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// An image decoded to RGBA only on first load (such as a ThumbHash blur on
/// an [ImageCache] miss), keeping decoding off widget builds.
class LazyRgbaImage extends ImageSource {
  const LazyRgbaImage(this.key, this.decode);
  final String key;
  final DecodedRgba? Function() decode;

  @override
  String get cacheKey => 'rgba:$key';

  @override
  bool operator ==(Object other) => other is LazyRgbaImage && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// Four artwork corner colours as packed 24-bit RGB ints (0xRRGGBB).
class Corners {
  const Corners(this.topLeft, this.topRight, this.bottomRight, this.bottomLeft);
  final int topLeft, topRight, bottomRight, bottomLeft;

  static int parseHex(Object? hex) => hex is String ? (int.tryParse(hex, radix: 16) ?? 0) & 0xffffff : 0;

  @override
  bool operator ==(Object other) =>
      other is Corners &&
      other.topLeft == topLeft &&
      other.topRight == topRight &&
      other.bottomRight == bottomRight &&
      other.bottomLeft == bottomLeft;

  @override
  int get hashCode => Object.hash(topLeft, topRight, bottomRight, bottomLeft);
}

/// Defers decoding backdrop corner colours until an item is focused or opened.
class LazyCorners {
  LazyCorners(this._compute);
  Corners? Function()? _compute;
  Corners? _value;

  Corners? get value {
    final compute = _compute;
    if (compute != null) {
      _compute = null;
      _value = compute();
    }
    return _value;
  }
}

class Artwork {
  const Artwork({this.image, this.backdrop, this.logo, this.showImage, this.showBackdrop, this.seasonImage, Corners? colors, LazyCorners? lazyColors})
      : _colors = colors,
        _lazyColors = lazyColors;

  /// The item's own poster; a still for episodes.
  final ArtRef? image;
  final ArtRef? backdrop;
  final ArtRef? logo;

  /// The show's poster & backdrop, for seasons and episodes.
  final ArtRef? showImage;
  final ArtRef? showBackdrop;

  /// The season's poster, for episodes.
  final ArtRef? seasonImage;
  final Corners? _colors;
  final LazyCorners? _lazyColors;

  /// Deferred corner-colour holder, shared without forcing decoding.
  LazyCorners? get lazyColors => _lazyColors;

  /// Four backdrop corner colours, decoded on first read when provided lazily.
  Corners? get colors => _colors ?? _lazyColors?.value;

  Artwork copyWith({ArtRef? image, ArtRef? backdrop, ArtRef? showImage, ArtRef? showBackdrop}) => Artwork(
        image: image ?? this.image,
        backdrop: backdrop ?? this.backdrop,
        logo: logo,
        showImage: showImage ?? this.showImage,
        showBackdrop: showBackdrop ?? this.showBackdrop,
        seasonImage: seasonImage,
        colors: _colors,
        lazyColors: _lazyColors,
      );
}

class Tag {
  const Tag(this.title, [this.id]);

  /// Null when the server gives none; the tag then can't list its titles.
  final String? id;
  final String title;
}

class Person {
  const Person({required this.name, this.id, this.role, this.photo});

  /// Null when the server gives none; the person then can't list their titles.
  final String? id;
  final String name;

  /// The character played.
  final String? role;
  final ArtRef? photo;
}

class AgeRating {
  const AgeRating(this.value, [this.country]);

  /// e.g. 'de' for FSK ratings; null for ratings such as 'PG-13'.
  final String? country;
  final String value;
}

class Ref {
  const Ref(this.id, {this.title, this.number});
  final String id;
  final String? title;
  final int? number;
}

class Episodes {
  const Episodes(this.total, this.watched);
  final int total, watched;
}

class Item {
  Item({
    required this.id,
    required this.kind,
    required this.title,
    this.art = const Artwork(),
    this.show,
    this.season,
    this.number,
    this.year,
    this.showYear,
    this.released,
    this.summary,
    this.tagline,
    this.studio,
    this.ageRating,
    this.audienceRating,
    this.duration,
    this.position,
    this.plays,
    this.episodes,
    this.count,
    this.library,
    this.genres,
    this.directors,
    this.cast,
    this.collections,
    this.guid,
    this.versions,
    this.markers,
    this.chapters,
    this.extras,
    this.next,
  });

  final String id;
  final Kind kind;
  final String title;

  /// The show of a season or episode.
  final Ref? show;

  /// The season of an episode.
  final Ref? season;

  /// Episode number, or season number for seasons.
  final int? number;
  final int? year;

  /// The show's first year, for seasons.
  final int? showYear;

  /// Release date as YYYY-MM-DD.
  final String? released;
  final String? summary;
  final String? tagline;
  final String? studio;
  final AgeRating? ageRating;

  /// Audience score out of 10.
  final double? audienceRating;
  final int? duration;

  /// Resume position.
  final int? position;

  /// Times played to the end.
  final int? plays;

  /// Episode counts for shows and seasons.
  final Episodes? episodes;

  /// Seasons of a show; items of a collection or playlist.
  final int? count;

  /// The library holding the item.
  final String? library;
  final Artwork art;
  final List<String>? genres;
  final List<String>? directors;
  final List<Person>? cast;
  final List<Tag>? collections;

  /// The title's identity beyond this server, by which its Watchlist knows it.
  final String? guid;

  /// Files of a movie or episode; detailed replies add their tracks.
  final List<Version>? versions;
  final List<Marker>? markers;
  final List<Chapter>? chapters;

  /// Trailers and other extras.
  final List<Item>? extras;

  /// The episode to watch next, for shows.
  final Item? next;

  /// Use the selected file's progress when the server tracks files separately.
  Item withVersionProgress(int index) {
    final file = versions?.elementAtOrNull(index);
    if (file == null || file.progress == null) return this;
    return copyWith(duration: file.duration, progress: file.progress);
  }

  /// This item with what a backend learns after converting it: chosen
  /// tracks, markers, chapters and the next episode.
  Item copyWith({
    List<Version>? versions,
    List<Marker>? markers,
    List<Chapter>? chapters,
    Item? next,
    int? duration,
    ({int? position, int plays})? progress,
  }) => Item(
        id: id,
        kind: kind,
        title: title,
        art: art,
        show: show,
        season: season,
        number: number,
        year: year,
        showYear: showYear,
        released: released,
        summary: summary,
        tagline: tagline,
        studio: studio,
        ageRating: ageRating,
        audienceRating: audienceRating,
        duration: duration ?? this.duration,
        position: progress == null ? position : progress.position,
        plays: progress?.plays ?? plays,
        episodes: episodes,
        count: count,
        library: library,
        genres: genres,
        directors: directors,
        cast: cast,
        collections: collections,
        guid: guid,
        versions: versions ?? this.versions,
        markers: markers ?? this.markers,
        chapters: chapters ?? this.chapters,
        extras: extras,
        next: next ?? this.next,
      );
}

enum Range { sdr, hdr10, hdr10plus, hlg, dv }

class VideoStream {
  const VideoStream({required this.range, this.codec, this.dvProfile, this.dvCompat});
  final String? codec;
  final Range range;

  /// Dolby Vision profile, e.g. 5, 7, 8 or 10, and the base layer's
  /// compatibility ID, e.g. 1 for HDR10 in profile 8.1.
  final int? dvProfile;
  final int? dvCompat;
}

enum DtsHd { ma, hra }

/// What an audio track sounds like, for labels such as "TrueHD Atmos 7.1".
class Sound {
  const Sound({this.codec, this.channels, this.atmos = false, this.dtsx = false, this.dtsHd});

  /// FFmpeg codec name, e.g. 'truehd', 'eac3' or 'dca'.
  final String? codec;

  /// Layout such as '5.1' or '2.0'.
  final String? channels;
  final bool atmos;
  final bool dtsx;

  /// DTS-HD Master Audio or High Resolution Audio.
  final DtsHd? dtsHd;
}

class AudioStream extends Sound {
  const AudioStream({
    required this.id,
    required this.selected,
    super.codec,
    super.channels,
    super.atmos,
    super.dtsx,
    super.dtsHd,
    this.index,
    this.language,
    this.name,
    this.title,
    this.format,
  });

  final int id;

  /// Position among all the file's streams; orders tracks as Kodi lists them.
  final int? index;

  /// BCP 47 tag such as 'de' or 'pt-BR'.
  final String? language;

  /// The server's name for the track, used when the language is unknown.
  final String? name;

  /// The track's own title from the file.
  final String? title;

  /// The server's format summary, e.g. 'EAC3 5.1'.
  final String? format;
  final bool selected;

  AudioStream withSelected(bool on) => AudioStream(
        id: id,
        selected: on,
        codec: codec,
        channels: channels,
        atmos: atmos,
        dtsx: dtsx,
        dtsHd: dtsHd,
        index: index,
        language: language,
        name: name,
        title: title,
        format: format,
      );
}

class SubtitleStream {
  const SubtitleStream({
    required this.id,
    required this.forced,
    required this.hearingImpaired,
    required this.selected,
    this.index,
    this.language,
    this.name,
    this.title,
    this.codec,
    this.file,
  });

  final int id;
  final int? index;
  final String? language;
  final String? name;
  final String? title;
  final String? codec;
  final bool forced;
  final bool hearingImpaired;

  /// Server path of a subtitle file next to the video.
  final String? file;
  final bool selected;

  SubtitleStream withSelected(bool on) => SubtitleStream(
        id: id,
        forced: forced,
        hearingImpaired: hearingImpaired,
        selected: on,
        index: index,
        language: language,
        name: name,
        title: title,
        codec: codec,
        file: file,
      );
}

class FileRef {
  const FileRef(this.id, this.path);
  final String id;

  /// The server path Kodi plays the file from.
  final String path;
}

class Version {
  const Version({
    required this.id,
    required this.thumbs,
    this.container,
    this.bitrate,
    this.resolution,
    this.videoCodec,
    this.size,
    this.duration,
    this.progress,
    this.file,
    this.sound,
    this.video,
    this.audio,
    this.subtitles,
  });

  final String id;
  final String? container;

  /// kbps.
  final int? bitrate;

  /// '4k', '1080', '720', 'sd' or another height.
  final String? resolution;
  final String? videoCodec;

  /// Bytes.
  final int? size;
  final int? duration;

  /// Per-file progress, or null when progress belongs to the whole item.
  final ({int? position, int plays})? progress;

  /// Seek previews are available.
  final bool thumbs;
  final FileRef? file;

  /// The main audio, from summaries that list no tracks.
  final Sound? sound;

  /// Tracks, present in detailed replies only.
  final VideoStream? video;
  final List<AudioStream>? audio;
  final List<SubtitleStream>? subtitles;

  Version copyWith({bool? thumbs, List<AudioStream>? audio, List<SubtitleStream>? subtitles}) => Version(
        id: id,
        thumbs: thumbs ?? this.thumbs,
        container: container,
        bitrate: bitrate,
        resolution: resolution,
        videoCodec: videoCodec,
        size: size,
        duration: duration,
        progress: progress,
        file: file,
        sound: sound,
        video: video,
        audio: audio ?? this.audio,
        subtitles: subtitles ?? this.subtitles,
      );
}

enum MarkerKind { intro, credits }

class Marker {
  const Marker(this.kind, this.start, this.end, {this.isFinal = false});
  final MarkerKind kind;
  final int start, end;

  /// Credits that run to the end, with nothing after them.
  final bool isFinal;
}

class Chapter {
  const Chapter({required this.start, this.title, this.end, this.image, this.version});

  /// The server's title, generic ones such as "Chapter 3" included.
  final String? title;
  final int start;
  final int? end;
  final ArtRef? image;

  /// The version whose times these are, when the server says.
  final String? version;
}

enum LibraryKind { movie, show }

class Library {
  const Library({required this.id, required this.title, required this.kind});
  final String id;
  final String title;
  final LibraryKind kind;
}

/// Orders for a library's titles; each server has its own name for them.
enum Sort { title, added, released, rating, watched, duration }

/// Fields a library's titles can be filtered by.
enum FilterField { genre, year, resolution, hdr, contentRating }

/// A library listing: its order, and which titles it keeps. Filter values
/// are the keys `filterValues` lists; HDR's only value is 'on'.
class TitleQuery {
  const TitleQuery({this.sort = Sort.title, this.unwatched = false, this.filters = const {}, this.person, this.collection});
  final Sort sort;
  final bool unwatched;
  final Map<FilterField, String> filters;

  /// Only titles featuring this person (a Person id).
  final String? person;

  /// Only titles in this collection (a collection Tag id).
  final String? collection;

  TitleQuery copyWith({Sort? sort, bool? unwatched, Map<FilterField, String>? filters}) =>
      TitleQuery(sort: sort ?? this.sort, unwatched: unwatched ?? this.unwatched, filters: filters ?? this.filters, person: person, collection: collection);
}

/// A value to filter by, with its label.
class Choice {
  const Choice(this.key, this.title);
  final String key, title;
}

/// Which part of a longer list to load.
class PageRange {
  const PageRange(this.start, this.size);
  final int start, size;
}

/// A page of a longer list, such as a library or a collection's items.
class Paged<T> {
  const Paged(this.total, this.items);
  final int total;
  final List<T> items;
}

/// A row of titles, such as Continue Watching or Recently Added.
class MediaRow {
  const MediaRow({required this.id, required this.title, required this.type, required this.items});

  /// Which row it is, e.g. 'home.continue'. Every backend uses the same ids
  /// for the same rows, so they share their translated titles.
  final String id;
  final String title;

  /// The row's item kind, or null when the row holds mixed kinds.
  final Kind? type;
  final List<Item> items;
}
