// Time-based scrubbing along the player's timeline. Discrete taps move by a
// fixed step; holding an arrow transitions into a smooth speed ramp bounded by
// the item's duration, independent of the remote's repeat rate.
//
// Kodi passes on presses but not releases, so a hold shows only in the time
// between presses. Kodi reads keys once per drawn frame, which rounds that
// time to whole frames.

import 'dart:math' as math;

import '../nav.dart';

/// Fixed jump in seconds for a single tap or deliberate quick taps.
const scrubTapStep = 10.0;

// Gap (seconds) that ends a gesture and resets the next press to a tap.
const _idleReset = 0.45;
// Gaps (seconds) below this come from a held key.
const _repeatGap = 0.1;
// So do two in a row below this; a single one can be a quick double tap.
const _likelyRepeatGap = 0.15;
// Gap (seconds) that ends a hold, so a tap right after it is a tap again.
const _holdRelease = 0.25;
// Slower repeats, such as a TV remote's over CEC, look like taps except that
// they're even: this many gaps in a row within this many seconds.
const _evenGaps = 12;
const _evenWithin = 0.025;

// Continuous scrub velocity bounds in seconds of video per real second.
const _baseSpeed = 25.0;
const _minTopSpeed = 15.0;
const _maxTopSpeed = 300.0;
const _fallbackTopSpeed = 120.0;
// Target real-time seconds to cross the entire item at top speed.
const _crossIn = 24.0;
// Seconds of continuous holding to reach top speed.
const _rampDuration = 4.5;

/// Stateful timeline scrubber driven by Left/Right arrow events and monotonic
/// event timestamps (in seconds).
class Scrubber {
  Direction? _dir;
  double _lastTime = double.negativeInfinity;
  // The latest gaps between presses that weren't a hold, oldest first.
  final _gaps = <double>[];
  bool _holding = false;
  // Whether presses are even enough to be slow repeats.
  bool _even = false;
  double _rampStart = 0;

  /// Reset hold state on commit, cancel, focus loss, OSD close, or item change.
  void reset() {
    _dir = null;
    _lastTime = double.negativeInfinity;
    _clearHold();
  }

  void _clearHold() {
    _gaps.clear();
    _holding = false;
    _even = false;
  }

  /// Advance [from] (seconds) in direction [d] at monotonic timestamp [now]
  /// (seconds), clamped to `[0, max(0, duration - 1)]`.
  double step({
    required Direction d,
    required double now,
    required double from,
    required double duration,
  }) {
    final sign = d == Direction.left ? -1.0 : 1.0;
    final maxPos = duration > 1 ? duration - 1 : 0.0;
    final dt = now - _lastTime;
    final fresh = _dir != d || !dt.isFinite || dt < 0 || dt > _idleReset;

    if (fresh || _holding && dt > _holdRelease) {
      _dir = d;
      _clearHold();
    } else if (!_holding) {
      _follow(dt);
    }
    var delta = scrubTapStep;
    if (_holding || _even) {
      final mid = math.max(0.0, (now - _rampStart) - dt / 2);
      final moved = _speed(mid, duration) * dt;
      // Even presses may still be taps, which never move less than a step.
      delta = _holding ? moved : math.max(scrubTapStep, moved);
    }
    _lastTime = now;
    return (from + sign * delta).clamp(0.0, maxPos).toDouble();
  }

  // Tell a hold from taps by [dt], the gap before the latest press.
  void _follow(double dt) {
    if (dt < _repeatGap || dt < _likelyRepeatGap && _gaps.isNotEmpty && _gaps.last < _likelyRepeatGap) {
      _holding = true;
      _rampStart = _lastTime;
      return;
    }
    _gaps.add(dt);
    if (_gaps.length > _evenGaps) _gaps.removeAt(0);
    final even = _gaps.length == _evenGaps && _gaps.reduce(math.max) - _gaps.reduce(math.min) <= _evenWithin;
    if (even && !_even) _rampStart = _lastTime;
    _even = even;
  }

  double _speed(double rampElapsed, double duration) {
    final top = duration > 0 ? (duration / _crossIn).clamp(_minTopSpeed, _maxTopSpeed) : _fallbackTopSpeed;
    final base = math.min(_baseSpeed, top);
    final p = (rampElapsed / _rampDuration).clamp(0.0, 1.0);
    return base + (top - base) * p * p;
  }
}
