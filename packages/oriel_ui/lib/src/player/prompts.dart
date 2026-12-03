// Skip intro and Up next, from Oriel's player/prompts.ts: when each prompt
// shows, how its countdown runs and what accepting it does. playback.dart
// starts this with the few things it needs from the playing item and its
// queue, and calls [updatePrompts] whenever the player or the playing item
// changes.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:oriel_kodi/oriel_kodi.dart';

import '../prefs.dart';
import 'playback.dart';

enum Prompt { intro, next }

/// The prompt playback shows without a key press.
final prompt = ValueNotifier<Prompt?>(null);

/// Automatic intro skip delay in seconds; pausing also pauses the countdown.
const introAfter = 5;

// Unless Skip credits is Off, Up next shows in the final credits, or
// _nextBeforeEnd s before the end without a credits marker. The next entry
// follows the end; Back on Up next cancels that. With Skip credits set to
// Automatically, Up next counts down _nextAfter s of playback in the credits,
// then starts the next entry.
/// Automatic Up next delay in seconds during credits; pausing also pauses it.
const nextAfter = 10;
const _nextBeforeEnd = 30;

/// Remaining intro countdown in seconds; null when inactive.
final introIn = ValueNotifier<int?>(null);

/// Seconds until the next entry starts, and the share of the countdown left
/// (0–1) when counting Kodi's position; null while Up next isn't showing.
final nextIn = ValueNotifier<int?>(null);
final nextShare = ValueNotifier<double?>(null);

/// True when the Up next countdown runs on the clock (credits) rather than
/// with Kodi's position.
final nextTimed = ValueNotifier(false);

/// What the prompts need from playback.
class PromptHost {
  const PromptHost({required this.playing, required this.hasNext, required this.cancelNext, required this.seekTo, required this.playNext});
  final Playback? Function() playing;
  final bool Function() hasNext;

  /// Back on Up next cancels the next entry's start at the end of the item.
  final void Function(bool cancelled) cancelNext;
  final void Function(double seconds) seekTo;

  /// Start the next entry; the argument reports this one complete.
  final void Function(bool fromCredits) playNext;
}

late PromptHost _host;
final _dismissed = <Prompt>{};
// A credits countdown starts the next entry before this one ends.
bool _nextOnCredits = false;
bool _nextStarted = false;

bool _duringIntro(Playback p, double t) => p.intro != null && t >= p.intro!.start && t < p.intro!.end - 3000;

/// Forget what the last item's prompts were doing, for a new item.
void resetPrompts() {
  prompt.value = null;
  _dismissed.clear();
}

/// Remove the prompt without dismissing it.
void hidePrompt() => prompt.value = null;

/// Accept the active prompt: skip the intro or start the next queue entry.
void acceptPrompt() {
  final p = _host.playing();
  final which = prompt.value;
  if (p == null || which == null) return;
  dismissPrompt();
  if (which == Prompt.intro && p.intro != null) _host.seekTo(p.intro!.end / 1000);
  if (which == Prompt.next) _host.playNext(true);
}

/// Dismiss the prompt and cancel its countdown; Up next also cancels autoplay.
void dismissPrompt() {
  final which = prompt.value;
  if (which == null) return;
  _dismissed.add(which);
  if (which == Prompt.next) _host.cancelNext(true);
  prompt.value = null;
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
    _since = null;
    if (!now.$1) return stopped();
    changed(left!);
    if (!playing) return;
    if (left == 0 && end()) return;
    _since = Stopwatch()..start();
    _arm();
  }

  void _arm() {
    final rem = left;
    if (rem == null) return;
    final step = rem % 1000;
    final wait = rem == 0 ? 1000 : (step == 0 ? 1000 : step);
    _timer = Timer(Duration(milliseconds: wait), () {
      _runDown();
      changed(left!);
      if (left == 0 && end()) return;
      _arm();
    });
  }

  /// A new countdown restarts the watch on the next update.
  void restart() => _was = null;
}

late _Countdown _intro;
late _Countdown _next;

/// Begin choosing prompts for the playing item.
void startPrompts(PromptHost h) {
  _host = h;
  _intro = _Countdown(
    counting: () => prompt.value == Prompt.intro && _intro.left != null,
    changed: (left) => introIn.value = (left / 1000).ceil(),
    stopped: () => introIn.value = null,
    // Check the marker again before skipping; a seek can have moved past it.
    end: () {
      final p = _host.playing();
      if (p == null || !_duringIntro(p, bridge.state.player.time * 1000)) return false;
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
      _host.playNext(true);
      return true;
    },
  );
  prompt.addListener(() {
    if (!_updating) updatePrompts(bridge.state);
  });
}

bool _updating = false;

/// Choose the prompt from the playing item, its markers and Kodi's position.
void updatePrompts(AppState state) {
  _updating = true;
  try {
    _choose(state);
  } finally {
    _updating = false;
  }
}

void _choose(AppState state) {
  final player = state.player;
  final p = _host.playing();
  final t = player.time * 1000;
  if (p != null && player.session == p.id && player.state != PlayerState.idle && player.state != PlayerState.loading) {
    final credits = p.credits;
    final inIntro = _duringIntro(p, t);
    final duration = player.duration;
    final creditsAt = credits?.start.toDouble() ?? (duration == null ? double.infinity : (duration - _nextBeforeEnd) * 1000);
    final inCredits = duration != null && t >= creditsAt;
    // Leaving the intro or the credits clears Back on its prompt, so seeking
    // back shows it again; for Up next that brings the autoplay back too.
    if (!inIntro) _dismissed.remove(Prompt.intro);
    if (!inCredits && _dismissed.remove(Prompt.next)) _host.cancelNext(false);
    final want = inIntro && !_dismissed.contains(Prompt.intro)
        ? Prompt.intro
        : inCredits && _host.hasNext() && !_dismissed.contains(Prompt.next) && prefs.skipCredits != CreditsMode.off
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

  final playing = player.state == PlayerState.playing;
  _intro.update(playing);

  // Up next in the credits counts playback on the clock, as Skip intro does.
  // Without a credits marker it counts Kodi's position to the end, where the
  // next entry follows. Manually shows no countdown.
  _next.update(playing);
  final duration = player.duration;
  if (prompt.value == Prompt.next && !_nextOnCredits) {
    final left = prefs.skipCredits == CreditsMode.auto && duration != null ? (duration - player.time).clamp(0, double.infinity) : null;
    nextIn.value = left?.ceil();
    nextShare.value = left == null ? null : (left / _nextBeforeEnd).clamp(0, 1).toDouble();
  }
}
