import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart' as media;
import 'package:oriel_ui/src/data.dart';
import 'package:oriel_ui/src/nav.dart';
import 'package:oriel_ui/src/player/playback.dart';
import 'package:oriel_ui/src/player/scrub.dart';
import 'package:oriel_ui/src/screens/osd.dart';
import 'package:oriel_ui/src/theme.dart';

double _simulateHold(
  Scrubber s, {
  required double interval,
  required double holdSeconds,
  required double duration,
  double initialDelay = 0,
  double startPos = 0,
  Direction d = Direction.right,
}) {
  var pos = startPos;
  var t = 100.0;
  pos = s.step(d: d, now: t, from: pos, duration: duration);
  t += initialDelay > 0 ? initialDelay : interval;
  final end = 100.0 + holdSeconds;
  while (t <= end + 1e-9) {
    pos = s.step(d: d, now: t, from: pos, duration: duration);
    t += interval;
  }
  return pos;
}

Widget _wrapOsd() => Directionality(
      textDirection: TextDirection.ltr,
      child: AppTheme(
        data: const AppThemeData(accent: Color(0xffe5a00d), reduceMotion: true),
        child: SizedBox(
          key: pageKey,
          width: 1920,
          height: 1080,
          child: const Scope(name: 'osd', child: Osd()),
        ),
      ),
    );

void main() {
  group('Scrubber', () {
    test('single taps move fixed 10 s and clamp to [0, duration - 1]', () {
      final s = Scrubber();
      expect(s.step(d: Direction.right, now: 10, from: 100, duration: 600), 110);
      expect(s.step(d: Direction.left, now: 20, from: 5, duration: 600), 0);
      expect(s.step(d: Direction.right, now: 30, from: 595, duration: 600), 599);
      expect(s.step(d: Direction.right, now: 40, from: 0, duration: 0), 0);
    });

    test('taps move 10 s each, however many and however fast', () {
      // People tap a little unevenly: 6% around the average gap here.
      const wobble = [0.05, -0.07, 0.02, 0.08, -0.04, -0.09, 0.06, 0.01, -0.05, 0.09, -0.02, 0.04];
      for (final frame in [1 / 60, 1 / 24]) {
        for (final gap in [0.18, 0.2, 0.25, 0.3, 0.35, 0.4]) {
          final s = Scrubber();
          var pos = 0.0, t = 10.0;
          for (var i = 0; i < 30; i++) {
            // Kodi reads keys once per frame.
            pos = s.step(d: Direction.right, now: (t / frame).ceil() * frame, from: pos, duration: 7200);
            t += gap * (1 + wobble[i % wobble.length]);
          }
          expect(pos, closeTo(300, 1e-6), reason: 'a tap every $gap s, frames of $frame s');
        }
      }
    });

    test('a quick double tap moves two steps', () {
      for (final gap in [0.11, 0.13, 0.15]) {
        final s = Scrubber();
        final once = s.step(d: Direction.right, now: 10, from: 0, duration: 7200);
        expect(s.step(d: Direction.right, now: 10 + gap, from: once, duration: 7200), 20);
      }
    });

    test('a tap soon after a hold is a tap again', () {
      final s = Scrubber();
      final at = _simulateHold(s, interval: 0.04, initialDelay: 0.4, holdSeconds: 5.0, duration: 7200);
      expect(s.step(d: Direction.right, now: 105.3, from: at, duration: 7200), closeTo(at + scrubTapStep, 1e-9));
    });

    test('infrared repeats near the tap limit hold without lurching', () {
      // 125 ms repeats after 500 ms, as Kodi's frames round them.
      for (final frame in [1 / 60, 1 / 24]) {
        final s = Scrubber();
        var pos = s.step(d: Direction.right, now: 100, from: 0, duration: 7200);
        var last = 100.0;
        final speeds = <double>[];
        for (var i = 0; i < 30; i++) {
          final now = ((100.5 + i * 0.125) / frame).ceil() * frame;
          final next = s.step(d: Direction.right, now: now, from: pos, duration: 7200);
          speeds.add((next - pos) / (now - last));
          pos = next;
          last = now;
        }
        // Tell the hold by its second repeat gap, then only speed up.
        final held = speeds.skip(3).toList();
        for (var i = 1; i < held.length; i++) {
          expect(held[i], greaterThanOrEqualTo(held[i - 1] - 1e-6));
        }
        expect(held.first, lessThan(30));
      }
    });

    test('slow even repeats speed up and never move less than a tap', () {
      final s = Scrubber();
      var pos = 0.0;
      final moves = <double>[];
      for (var i = 0; i < 40; i++) {
        final next = s.step(d: Direction.right, now: 10 + i * 0.3, from: pos, duration: 7200);
        moves.add(next - pos);
        pos = next;
      }
      expect(moves.every((m) => m >= scrubTapStep - 1e-6), isTrue);
      expect(moves.last, greaterThan(60));
    });

    test('continuous hold speed is independent of remote repeat rate', () {
      // Compare 30 Hz BT/HID, 15 Hz keyboard, and 10 Hz IR over a 4 s hold on a 2-hour movie.
      final fast30 = _simulateHold(Scrubber(), interval: 1 / 30, initialDelay: 0.4, holdSeconds: 4.0, duration: 7200);
      final mid15 = _simulateHold(Scrubber(), interval: 1 / 15, initialDelay: 0.4, holdSeconds: 4.0, duration: 7200);
      final ir10 = _simulateHold(Scrubber(), interval: 0.10, holdSeconds: 4.0, duration: 7200);
      final slow5 = _simulateHold(Scrubber(), interval: 0.20, holdSeconds: 4.0, duration: 7200);

      // 30 Hz and 15 Hz remotes produce nearly the same distance (within 5%).
      expect((fast30 - mid15).abs(), lessThan(fast30 * 0.05));
      // None of them explode across the movie in 4 s (all well under 10 minutes).
      for (final pos in [fast30, mid15, ir10, slow5]) {
        expect(pos, greaterThan(150));
        expect(pos, lessThan(600));
      }
    });

    test('direction reversal immediately resets to a 10 s nudge', () {
      final s = Scrubber();
      final at = _simulateHold(s, interval: 0.04, initialDelay: 0.4, holdSeconds: 5.0, duration: 7200);
      // Reverse only 50 ms later after reaching top speed.
      final nudged = s.step(d: Direction.left, now: 105.05, from: at, duration: 7200);
      expect(nudged, closeTo(at - scrubTapStep, 1e-9));
    });

    test('idle pause and explicit reset both return to a 10 s tap', () {
      final s = Scrubber();
      final at = _simulateHold(s, interval: 0.04, initialDelay: 0.4, holdSeconds: 5.0, duration: 7200);
      // Pause 0.5 s (> idleReset) then tap right.
      final afterPause = s.step(d: Direction.right, now: 105.5, from: at, duration: 7200);
      expect(afterPause, closeTo(at + scrubTapStep, 1e-9));

      // Hold again, then reset explicitly (e.g. on commit or focus loss).
      final at2 = _simulateHold(s, interval: 0.04, initialDelay: 0.4, holdSeconds: 3.0, duration: 7200);
      s.reset();
      final afterReset = s.step(d: Direction.right, now: 103.05, from: at2, duration: 7200);
      expect(afterReset, closeTo(at2 + scrubTapStep, 1e-9));
    });

    test('queued bursts with zero dt and backwards clock do not teleport', () {
      final s = Scrubber();
      var pos = s.step(d: Direction.right, now: 10.0, from: 100, duration: 7200);
      pos = s.step(d: Direction.right, now: 10.04, from: pos, duration: 7200);
      final beforeBurst = pos;
      // Three events delivered with identical timestamp add 0 s.
      for (var i = 0; i < 3; i++) {
        pos = s.step(d: Direction.right, now: 10.04, from: pos, duration: 7200);
      }
      expect(pos, beforeBurst);

      // Clock moving backwards resets cleanly to one tap.
      final afterBackwards = s.step(d: Direction.right, now: 9.0, from: pos, duration: 7200);
      expect(afterBackwards, closeTo(pos + scrubTapStep, 1e-9));
    });

    test('top speed scales with item duration', () {
      final shortClip = _simulateHold(Scrubber(), interval: 0.04, initialDelay: 0.4, holdSeconds: 6.0, duration: 300);
      final episode = _simulateHold(Scrubber(), interval: 0.04, initialDelay: 0.4, holdSeconds: 6.0, duration: 2700);
      final movie = _simulateHold(Scrubber(), interval: 0.04, initialDelay: 0.4, holdSeconds: 6.0, duration: 7200);

      // Short clip stays gentle (doesn't slam into the end in 6 s).
      expect(shortClip, lessThan(150));
      expect(episode, greaterThan(shortClip));
      expect(movie, greaterThan(episode));
      // Even on a 2-hour movie, 6 s of holding moves ~10–18 min, not the whole film.
      expect(movie, lessThan(1200));
    });
  });

  testWidgets('Back cancels an active scrub without closing the OSD', (tester) async {
    addTearDown(() {
      player.setForTest(current: null, queue: null);
      appSteady.value = appState.value = AppState.fromJson(const {});
    });

    final item = media.Item(id: 'm1', kind: media.Kind.movie, title: 'Movie', duration: 7200000);
    player.setForTest(
      current: Playback(
        id: 's1',
        item: item,
        heading: 'Movie',
        subheading: '',
        audio: const [],
        subtitles: const [],
        audioId: 0,
        subtitleId: 0,
        allCredits: const [],
        chapters: const [],
        hasThumbs: false,
        quality: 0,
        version: 0,
      ),
    );
    appSteady.value = appState.value = AppState.fromJson({
      'mode': 'osd',
      'player': {'state': 'playing', 'time': 100, 'duration': 7200, 'session': 's1'},
    });

    await tester.pumpWidget(_wrapOsd());
    nav.setScope('osd', fresh: true);
    await tester.pump();

    // Move up to scrubber and scrub right (+10 s -> 1:50).
    nav.move(Direction.up);
    await tester.pump();
    nav.move(Direction.right);
    await tester.pump();
    expect(find.text('1:50'), findsAtLeastNWidgets(1));

    // First Back cancels the scrub (handled by OSD's BackHandler) and restores live time (1:40).
    expect(nav.back(), isTrue);
    await tester.pump();
    expect(find.text('1:50'), findsNothing);
    expect(find.text('1:40'), findsOneWidget);

    // Second Back has no scrub handler left, allowing the app to close the OSD.
    expect(nav.back(), isFalse);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });
}
