// Critic and audience rating badges with source icons and formatted scores.

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:oriel_media/oriel_media.dart';

import '../format.dart';
import '../theme.dart';
import 'text.dart';

/// A horizontal row of critic/audience ratings with source icons.
class RatingsRow extends StatelessWidget {
  const RatingsRow(
    this.ratings, {
    super.key,
    this.fontSize = T.meta,
    this.iconSize = 22,
    this.color = C.ink2,
    this.itemGap = 16,
    this.iconGap = 6,
  });

  final List<Rating> ratings;
  final double fontSize, iconSize, itemGap, iconGap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final shown = <(Rating, String)>[];
    for (final r in ratings) {
      final text = ratingText(r);
      if (text.isNotEmpty) shown.add((r, text));
    }
    if (shown.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        for (final (i, (r, text)) in shown.indexed) ...[
          if (i > 0) SizedBox(width: itemGap),
          RatingIcon(r.source, size: iconSize, color: color),
          SizedBox(width: iconGap),
          OrielText(text, maxLines: 1, softWrap: false, style: inter(fontSize, color: color, features: tabular)),
        ],
      ],
    );
  }
}

/// Source mark for a [RatingSource].
class RatingIcon extends StatelessWidget {
  const RatingIcon(this.source, {super.key, this.size = 22, this.color = C.ink2});
  final RatingSource source;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => switch (source) {
        RatingSource.imdb => _pill(
            label: 'IMDb',
            width: size * 1.7,
            height: size * 0.9,
            fontSize: size * 0.56,
            textColor: const Color(0xff000000),
            decoration: BoxDecoration(color: const Color(0xfff5c518), borderRadius: BorderRadius.circular(size * 0.16)),
          ),
        RatingSource.tmdb => _pill(
            label: 'TMDB',
            width: size * 1.8,
            height: size * 0.9,
            fontSize: size * 0.48,
            textColor: const Color(0xff0d253f),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xff90cea1), Color(0xff3cbec9), Color(0xff01b4e4)]),
              borderRadius: BorderRadius.circular(size * 0.16),
            ),
          ),
        RatingSource.tvdb => _pill(
            label: 'TVDB',
            width: size * 1.75,
            height: size * 0.9,
            fontSize: size * 0.48,
            textColor: const Color(0xffffffff),
            decoration: BoxDecoration(color: const Color(0xff227d3a), borderRadius: BorderRadius.circular(size * 0.16)),
          ),
        _ => SizedBox.square(dimension: size, child: CustomPaint(painter: _MarkPainter(source, color))),
      };

  Widget _pill({
    required String label,
    required double width,
    required double height,
    required double fontSize,
    required Color textColor,
    required BoxDecoration decoration,
  }) =>
      Container(
        width: width,
        height: height,
        decoration: decoration,
        alignment: Alignment.center,
        child: OrielText(
          label,
          maxLines: 1,
          softWrap: false,
          style: inter(fontSize, weight: w750, height: 1, letterSpacing: -0.4, color: textColor),
        ),
      );
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.source, this.color);
  final RatingSource source;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    switch (source) {
      case RatingSource.rottenFresh:
        _tomato(canvas);
      case RatingSource.rottenCertified:
        _certified(canvas);
      case RatingSource.rottenRotten:
        _splat(canvas);
      case RatingSource.rottenAudienceFresh:
        _popcornUpright(canvas);
      case RatingSource.rottenAudienceSpilled:
        _popcornSpilled(canvas);
      case RatingSource.star:
        _star(canvas, color);
      case RatingSource.imdb || RatingSource.tmdb || RatingSource.tvdb:
        break;
    }
  }

  void _tomato(Canvas canvas) {
    // Plump red tomato body.
    final body = Paint()..color = const Color(0xfffa320a);
    canvas.drawOval(Rect.fromCenter(center: const Offset(12, 14.2), width: 17.6, height: 14.8), body);
    // Subtle gloss highlight.
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(8.6, 11.4), width: 4.2, height: 2.2),
      Paint()..color = const Color(0x55ff9e80),
    );
    // Green calyx and stem.
    final leaf = Paint()..color = const Color(0xff00912d);
    final calyx = Path()
      ..moveTo(12, 6.4)
      ..lineTo(14.5, 4.4)
      ..lineTo(14.0, 7.2)
      ..lineTo(18.2, 6.8)
      ..lineTo(14.8, 9.2)
      ..lineTo(16.4, 11.4)
      ..lineTo(12.2, 9.8)
      ..lineTo(8.0, 11.6)
      ..lineTo(9.4, 9.0)
      ..lineTo(5.8, 7.0)
      ..lineTo(10.0, 7.2)
      ..lineTo(9.8, 4.2)
      ..close();
    canvas.drawPath(calyx, leaf);
    canvas.drawLine(
      const Offset(12, 7.0),
      const Offset(11.3, 2.8),
      Paint()
        ..color = const Color(0xff00912d)
        ..strokeWidth = 1.9
        ..strokeCap = StrokeCap.round,
    );
  }

  void _certified(Canvas canvas) {
    // Bottom ribbon tabs.
    final ribbon = Paint()..color = const Color(0xff00912d);
    final leftTab = Path()
      ..moveTo(7.4, 17.4)
      ..lineTo(4.6, 22.4)
      ..lineTo(8.2, 21.6)
      ..lineTo(10.2, 23.0)
      ..lineTo(11.0, 18.6)
      ..close();
    final rightTab = Path()
      ..moveTo(16.6, 17.4)
      ..lineTo(19.4, 22.4)
      ..lineTo(15.8, 21.6)
      ..lineTo(13.8, 23.0)
      ..lineTo(13.0, 18.6)
      ..close();
    canvas.drawPath(leftTab, ribbon);
    canvas.drawPath(rightTab, ribbon);
    // Gold seal disc with ring.
    canvas.drawCircle(const Offset(12, 10.8), 9.6, Paint()..color = const Color(0xffffd700));
    canvas.drawCircle(
      const Offset(12, 10.8),
      8.1,
      Paint()
        ..color = const Color(0xffe09f00)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1,
    );
    // Centered tomato inside the seal.
    canvas.save();
    canvas.translate(12, 10.8);
    canvas.scale(0.66);
    canvas.translate(-12, -13);
    _tomato(canvas);
    canvas.restore();
  }

  void _splat(Canvas canvas) {
    final p = Paint()..color = const Color(0xff0ac855);
    const lobes = 7;
    final path = Path();
    for (var i = 0; i < lobes; i++) {
      final a0 = (i / lobes) * math.pi * 2 - math.pi / 2;
      final a1 = ((i + 0.5) / lobes) * math.pi * 2 - math.pi / 2;
      final a2 = ((i + 1) / lobes) * math.pi * 2 - math.pi / 2;
      final outer = i.isEven ? 10.4 : 8.8;
      final inner = 4.8;
      final p0 = Offset(12 + math.cos(a0) * inner, 12 + math.sin(a0) * inner);
      final tip = Offset(12 + math.cos(a1) * outer, 12 + math.sin(a1) * outer);
      final p2 = Offset(12 + math.cos(a2) * inner, 12 + math.sin(a2) * inner);
      if (i == 0) path.moveTo(p0.dx, p0.dy);
      path.quadraticBezierTo(tip.dx, tip.dy, p2.dx, p2.dy);
    }
    path.close();
    canvas.drawPath(path, p);
    canvas.drawCircle(const Offset(12, 12), 5.6, p);
    canvas.drawCircle(const Offset(19.8, 5.2), 1.4, p);
    canvas.drawCircle(const Offset(4.4, 18.6), 1.2, p);
  }

  void _popcornUpright(Canvas canvas) {
    // Popcorn puffs overflowing the top.
    final corn = Paint()..color = const Color(0xffffd700);
    final puff = Paint()..color = const Color(0xfffff099);
    for (final (x, y, r) in [
      (7.4, 9.2, 2.9),
      (10.4, 6.8, 3.2),
      (14.0, 7.0, 3.1),
      (16.8, 9.2, 2.8),
      (12.2, 5.2, 2.7),
      (12.0, 9.6, 3.0),
    ]) {
      canvas.drawCircle(Offset(x, y), r, corn);
    }
    canvas.drawCircle(const Offset(10.0, 6.2), 1.0, puff);
    canvas.drawCircle(const Offset(14.4, 6.6), 1.0, puff);
    // Tapered striped bucket.
    final bucket = Path()
      ..moveTo(5.0, 10.0)
      ..lineTo(19.0, 10.0)
      ..lineTo(16.8, 22.0)
      ..lineTo(7.2, 22.0)
      ..close();
    canvas.save();
    canvas.clipPath(bucket);
    canvas.drawRect(const Rect.fromLTWH(4, 10, 16, 12.5), Paint()..color = const Color(0xffffffff));
    final red = Paint()..color = const Color(0xfffa320a);
    canvas.drawRect(const Rect.fromLTWH(5.0, 10, 2.8, 12.5), red);
    canvas.drawRect(const Rect.fromLTWH(10.6, 10, 2.8, 12.5), red);
    canvas.drawRect(const Rect.fromLTWH(16.2, 10, 2.8, 12.5), red);
    canvas.restore();
  }

  void _popcornSpilled(Canvas canvas) {
    // Tipped green-and-white striped bucket on the left.
    final bucket = Path()
      ..moveTo(2.4, 8.0)
      ..lineTo(14.2, 6.0)
      ..lineTo(14.2, 19.6)
      ..lineTo(2.4, 17.6)
      ..close();
    canvas.save();
    canvas.clipPath(bucket);
    canvas.drawRect(const Rect.fromLTWH(2, 5.5, 13, 14.5), Paint()..color = const Color(0xffffffff));
    final green = Paint()..color = const Color(0xff04a53c);
    canvas.drawRect(const Rect.fromLTWH(2, 6.0, 13, 2.8), green);
    canvas.drawRect(const Rect.fromLTWH(2, 11.4, 13, 2.8), green);
    canvas.drawRect(const Rect.fromLTWH(2, 16.8, 13, 2.8), green);
    canvas.restore();
    // Spilled yellow popcorn tumbling out to the right.
    final corn = Paint()..color = const Color(0xffffd700);
    for (final (x, y, r) in [
      (16.0, 11.4, 2.4),
      (17.4, 15.2, 2.5),
      (15.6, 18.2, 2.2),
      (20.2, 17.4, 2.1),
      (19.4, 20.6, 1.8),
    ]) {
      canvas.drawCircle(Offset(x, y), r, corn);
    }
  }

  void _star(Canvas canvas, Color c) {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final r = i.isEven ? 10.2 : 4.3;
      final a = (i * math.pi / 5) - math.pi / 2;
      final x = 12 + math.cos(a) * r;
      final y = 12.4 + math.sin(a) * r;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = c);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.source != source || old.color != color;
}
