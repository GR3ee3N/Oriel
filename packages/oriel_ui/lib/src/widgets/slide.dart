// Smooth ValueNotifier-backed translation offset shared by Shelf, Grid,
// TileRow, and People so scroll animations don't rebuild their child subtrees.

import 'package:flutter/widgets.dart';

import '../theme.dart';

/// Drives a [ValueNotifier<double>] with an [AnimationController], using
/// [ease] and jumping immediately when [Duration.zero] is passed.
class SlideOffset {
  SlideOffset(TickerProvider vsync, {double initial = 0, this.onChange})
      : _from = initial,
        _to = initial,
        notifier = ValueNotifier<double>(initial),
        _controller = AnimationController(vsync: vsync) {
    _curved = _controller.drive(CurveTween(curve: ease));
    _controller.addListener(_tick);
  }

  final ValueNotifier<double> notifier;
  final void Function(double value)? onChange;
  final AnimationController _controller;
  late final Animation<double> _curved;
  double _from, _to;

  double get value => notifier.value;
  double get target => _to;

  void _tick() {
    final v = _from + (_to - _from) * _curved.value;
    notifier.value = v;
    onChange?.call(v);
  }

  void jumpTo(double target) {
    _controller.stop();
    _from = _to = target;
    notifier.value = target;
    onChange?.call(target);
  }

  void animateTo(double target, Duration duration) {
    if (target == _to && (_controller.isAnimating || notifier.value == target)) return;
    if (duration == Duration.zero) {
      jumpTo(target);
      return;
    }
    _from = notifier.value;
    _to = target;
    _controller
      ..duration = duration
      ..forward(from: 0);
  }

  void dispose() {
    _controller.removeListener(_tick);
    _controller.dispose();
    notifier.dispose();
  }
}
