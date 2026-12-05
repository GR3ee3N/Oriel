import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_jellyfin/src/convert.dart' as jf_convert;
import 'package:oriel_media/oriel_media.dart';
import 'package:oriel_ui/src/player/chapters.dart';
import 'package:oriel_ui/src/player/playback.dart';
import 'package:oriel_ui/src/player/queue.dart';
import 'package:oriel_ui/src/player/tracks.dart';

class _FakeThumbs implements Thumbs {
  @override
  Frame? frameAt(double seconds) => null;
}

class _FakePlayback implements PlaybackBackend {
  int thumbsCalls = 0;
  bool failFirstThumbs = false;
  bool failSaveTrack = false;
  final List<(String, String)> sessionPathCalls = [];

  @override
  Future<Thumbs?> thumbs(Item item, int version) async {
    thumbsCalls++;
    if (failFirstThumbs && thumbsCalls == 1) throw StateError('transient');
    return _FakeThumbs();
  }

  @override
  String sessionPath(String path, String session) {
    sessionPathCalls.add((path, session));
    return '/resolved/$session/$path';
  }

  @override
  Future<void> saveTrack(Item item, int version, TrackKind kind, int id) async {
    if (failSaveTrack) throw StateError('save failed');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeProvider implements Provider {
  _FakeProvider(this.playback);
  @override
  final PlaybackBackend playback;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('chaptersFor filters to the chosen version, rejects negative index and trims blank titles', () {
    final item = Item(
      id: 'm1',
      kind: Kind.movie,
      title: 'Movie',
      duration: 600000,
      versions: const [
        Version(id: 'v1', duration: 600000, thumbs: false),
        Version(id: 'v2', duration: 600000, thumbs: false),
      ],
      chapters: const [
        Chapter(start: 0, title: '   ', version: 'v1'),
        Chapter(start: 60000, title: 'V1 Chapter', version: 'v1'),
        Chapter(start: 120000, title: 'V2 Only', version: 'v2'),
      ],
    );

    expect(chaptersFor(item, -1), isEmpty);
    final v1 = chaptersFor(item, 0);
    expect(v1.map((c) => c.title).toList(), [null, 'V1 Chapter']);
    expect(v1.map((c) => c.start).toList(), [0.0, 60.0]);

    final v2 = chaptersFor(item, 1);
    expect(v2.map((c) => c.title).toList(), ['V2 Only']);
    expect(v2.map((c) => c.start).toList(), [120.0]);
  });

  test('merge keeps Queue.start non-negative when entries are prepended before the window', () {
    final a = QueueEntry('a', Item(id: 'a', kind: Kind.episode, title: 'A'));
    final b = QueueEntry('b', Item(id: 'b', kind: Kind.episode, title: 'B'));
    final x = QueueEntry('x', Item(id: 'x', kind: Kind.episode, title: 'X'));
    final have = Queue(id: 'q', total: 3, shuffled: false, start: 0, entries: [a, b]);
    final got = Queue(id: 'q', total: 3, shuffled: false, start: 0, entries: [x, a, b]);

    final merged = merge(have, got);
    expect(merged.start, 0);
    expect(merged.entries.map((e) => e.entry).toList(), ['x', 'a', 'b']);
    expect(position(merged, 'x'), 1);
    expect(position(merged, 'a'), 2);
  });

  test('audioTracks and subtitleTracks match uppercase and mixed-case language tags', () {
    const version = Version(
      id: 'v1',
      thumbs: false,
      audio: [
        AudioStream(id: 1, index: 0, language: 'EN', selected: true),
        AudioStream(id: 2, index: 1, language: 'pt-br', selected: false),
        AudioStream(id: 3, index: 2, language: 'ZH-HANS', selected: false),
      ],
      subtitles: [
        SubtitleStream(id: 4, index: 3, language: 'FR-CA', forced: false, hearingImpaired: false, selected: false),
      ],
    );
    expect(audioTracks(version).map((t) => t.label).toList(), ['English', 'Brazilian Portuguese', 'Simplified Chinese']);
    expect(subtitleTracks(version).map((t) => t.label).toList(), ['Canadian French']);
  });

  test('Jellyfin assigns non-zero track ids when FFmpeg stream index is 0', () {
    final item = jf_convert.item({
      'Id': 'm1',
      'Type': 'Movie',
      'Name': 'Stream Zero',
      'MediaSources': [
        {
          'Id': 's1',
          'DefaultAudioStreamIndex': 0,
          'DefaultSubtitleStreamIndex': 0,
          'MediaStreams': [
            {'Type': 'Audio', 'Index': 0, 'Codec': 'aac', 'Language': 'eng'},
            {'Type': 'Subtitle', 'Index': 0, 'Codec': 'srt', 'Language': 'eng'},
          ],
        },
      ],
    });
    final v = item.versions!.single;
    expect(v.audio!.single.id, isNonZero);
    expect(v.audio!.single.index, 0);
    expect(v.audio!.single.selected, isTrue);
    expect(v.subtitles!.single.id, isNonZero);
    expect(v.subtitles!.single.index, 0);
    expect(v.subtitles!.single.selected, isTrue);
  });

  test('PlayerController retries thumbs after error, resolves sidecar subtitle paths and reverts failed transcode track saves', () async {
    final fakePb = _FakePlayback()..failFirstThumbs = true;
    final controller = PlayerController();
    addTearDown(controller.dispose);
    final item = Item(id: 'm1', kind: Kind.movie, title: 'Movie', duration: 600000);
    final sub = const Track(id: 5, label: 'English', detail: 'SRT', kodi: -1, file: 'subtitle:3', selected: false);
    final p = Playback(
      id: 'sess-1',
      item: item,
      heading: 'Movie',
      subheading: '',
      audio: const [Track(id: 1, label: 'English', detail: '', kodi: 0, selected: true), Track(id: 2, label: 'German', detail: '', kodi: 1, selected: false)],
      subtitles: [sub],
      audioId: 1,
      subtitleId: 0,
      allCredits: const [],
      chapters: const [],
      hasThumbs: true,
      quality: 0,
      version: 0,
      transcoded: false,
    );
    controller.setForTest(current: p, source: _FakeProvider(fakePb));

    // 1. Transient thumbs error returns null once, then retries and caches on success.
    expect(await controller.thumbs(), isNull);
    expect(await controller.thumbs(), isNotNull);
    expect(await controller.thumbs(), isNotNull);
    expect(fakePb.thumbsCalls, 2);

    // 2. Direct-play sidecar subtitle switch runs sessionPath().
    controller.chooseSubtitle(sub);
    expect(fakePb.sessionPathCalls, [('subtitle:3', 'sess-1')]);

    // 3. Failed saveTrack during transcoding reverts audioId.
    p.transcoded = true;
    fakePb.failSaveTrack = true;
    controller.chooseAudio(p.audio[1]);
    expect(p.audioId, 2);
    await Future<void>.delayed(Duration.zero);
    expect(p.audioId, 1);
  });
}
