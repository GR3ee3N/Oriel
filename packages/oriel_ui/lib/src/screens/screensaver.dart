// The browsing screensaver.
// The add-on keeps Kodi's own screensaver off, since it would show Kodi's
// menu. After Kodi's idle delay this cross-fades library artwork every 15 s,
// with the title and clock swapping corners against burn-in. Between fades
// nothing moves, so the app draws no frames.

import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../format.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/hero.dart';
import '../widgets/image.dart';
import '../widgets/info.dart';
import '../widgets/text.dart';

const _every = Duration(seconds: 15);

typedef _Picture = ({Item item, String title, int? year, ArtRef backdrop});

/// Home row items with artwork, shuffled; episodes and seasons use their show's.
Future<List<_Picture>> _pictures() async {
  final rows = await session.provider.home();
  final seen = <ArtRef>{};
  final out = <_Picture>[];
  for (final r in rows) {
    for (final m in r.items) {
      final backdrop = backdropOf(m);
      if (backdrop == null || !seen.add(backdrop)) continue;
      final show = m.kind == Kind.episode || m.kind == Kind.season;
      out.add((item: m, title: show ? (m.show?.title ?? m.title) : m.title, year: m.kind == Kind.season ? m.showYear : m.year, backdrop: backdrop));
    }
  }
  return out..shuffle(Random());
}

class Screensaver extends StatefulWidget {
  const Screensaver({super.key});

  @override
  State<Screensaver> createState() => _ScreensaverState();
}

class _ScreensaverState extends State<Screensaver> with SingleTickerProviderStateMixin {
  List<_Picture>? _list;
  ImageSource? _previous;
  ImageSource? _current;
  late final AnimationController _fade = AnimationController(vsync: this, value: 1)..addStatusListener(_onFadeStatus);
  AppThemeData _theme = AppTheme.fallback;
  int _n = 0;
  ({String title, ImageSource? logo, String line})? _slide;
  int _corner = 0;
  String _time = hhmm(DateTime.now());
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _pictures().then((l) => _list = l).catchError((Object e) {
      log('screensaver: $e');
      return <_Picture>[];
    }).whenComplete(_next);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _theme = AppTheme.of(context);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _fade.dispose();
    super.dispose();
  }

  void _onFadeStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    if (_previous != null) setState(() => _previous = null);
  }

  Future<void> _next() async {
    if (!mounted || !session.hasProvider) return;
    final list = _list ?? const [];
    if (list.isNotEmpty) {
      final p = list[_n++ % list.length];
      final source = session.provider.image(p.backdrop, 1920, 1080);
      if (source != null) await preload(source);
      if (!mounted || !session.hasProvider) return;
      final logo = await logoReady(p.item);
      if (!mounted) return;
      final instant = _theme.reduceMotion;
      setState(() {
        _previous = instant ? null : _current;
        _current = source;
        _slide = (title: clean(p.title), logo: logo, line: [if (p.year != null) '${p.year}', clean(p.item.tagline)].where((s) => s.isNotEmpty).join(' · '));
        _corner = (_corner + 1) % 2;
        _fade.value = instant ? 1 : 0;
      });
      if (!instant) _fade.animateTo(1, duration: const Duration(seconds: 2));
    }
    if (!mounted) return;
    final now = DateTime.now();
    final time = hhmm(now);
    if (time != _time) setState(() => _time = time);
    final delay = list.isNotEmpty ? _every : Duration(milliseconds: 60000 - now.millisecondsSinceEpoch % 60000 + 50);
    _timer = Timer(delay, _next);
  }

  static const _shadow = [Shadow(color: Color(0x99000000), offset: Offset(0, 2), blurRadius: 12)];

  @override
  Widget build(BuildContext context) {
    final s = _slide;
    final right = _corner == 1;
    final prev = _previous;
    final curr = _current;
    return ColoredBox(
      color: const Color(0xff000000),
      child: Stack(children: [
        if (prev != null)
          Positioned.fill(
            child: Image(image: imageProvider(prev), key: ValueKey(prev.cacheKey), fit: BoxFit.cover, gaplessPlayback: true),
          ),
        if (curr != null)
          Positioned.fill(
            child: Image(
              image: imageProvider(curr),
              key: ValueKey(curr.cacheKey),
              fit: BoxFit.cover,
              opacity: _fade.isCompleted ? null : _fade,
              gaplessPlayback: true,
            ),
          ),
        // Dim the artwork, with extra shade beneath the text.
        const Positioned.fill(child: ColoredBox(color: Color(0x6b000000))),
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(0xbf000000), Color(0x00000000)], stops: [0, 0.45]),
            ),
          ),
        ),
        if (s != null)
          Positioned(
            left: right ? null : D.edge,
            right: right ? D.edge : null,
            bottom: 100,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: Column(crossAxisAlignment: right ? CrossAxisAlignment.end : CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                if (s.logo != null)
                  ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560, maxHeight: 180), child: Image(image: imageProvider(s.logo!), fit: BoxFit.contain))
                else
                  OrielText(s.title, textAlign: right ? TextAlign.right : TextAlign.left, style: inter(64, weight: w750, height: 1.2).copyWith(shadows: _shadow)),
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: OrielText(s.line, textAlign: right ? TextAlign.right : TextAlign.left, style: inter(T.fsMeta, color: const Color(0xbfffffff), height: 1.35).copyWith(shadows: _shadow)),
                ),
              ]),
            ),
          ),
        Positioned(
          top: 60,
          left: right ? D.edge : null,
          right: right ? null : D.edge,
          child: OrielText(_time, style: inter(64, weight: w650, color: const Color(0xd9ffffff), features: tabular).copyWith(shadows: _shadow)),
        ),
      ]),
    );
  }
}
