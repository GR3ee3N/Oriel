// 24-unit vector icons for the browse and playback interfaces.

import 'package:flutter/widgets.dart';
import 'package:oriel_media/oriel_media.dart';

/// Library icon: film strip for movies, screen for shows.
String libraryIcon(LibraryKind kind) => kind == LibraryKind.movie ? 'movie' : 'show';

class _Shape {
  _Shape(this.path, {this.stroke = true, this.fill = false});
  final Path path;
  final bool stroke, fill;
}

Path _rrect(double x, double y, double w, double h, double r) =>
    Path()..addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)));

Path _circle(double cx, double cy, double r) => Path()..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r));

Path _lines(List<(double, double, double, double)> segs) {
  final p = Path();
  for (final (x1, y1, x2, y2) in segs) {
    p
      ..moveTo(x1, y1)
      ..lineTo(x2, y2);
  }
  return p;
}

Path _poly(List<(double, double)> pts, {bool close = false}) {
  final p = Path()..moveTo(pts.first.$1, pts.first.$2);
  for (var i = 1; i < pts.length; i++) {
    p.lineTo(pts[i].$1, pts[i].$2);
  }
  if (close) p.close();
  return p;
}

final _builders = <String, List<_Shape> Function()>{
  'search': () => [_Shape(_circle(11, 11, 7)), _Shape(_lines([(20, 20, 16, 16)]))],
  'home': () => [
        _Shape(_poly([(4, 11), (12, 4), (20, 11)])),
        _Shape(_poly([(6, 9.5), (6, 20), (18, 20), (18, 9.5)])),
      ],
  'watchlist': () => [_Shape(_poly([(7, 4), (17, 4), (17, 20), (12, 16), (7, 20)], close: true))],
  'watchlistOn': () => [_Shape(_poly([(7, 4), (17, 4), (17, 20), (12, 16), (7, 20)], close: true), fill: true)],
  'movie': () => [
        _Shape(_rrect(3, 5, 18, 14, 2)),
        _Shape(_lines([(3, 9, 21, 9), (8, 5, 8, 9), (16, 5, 16, 9), (8, 15, 8, 19), (16, 15, 16, 19), (3, 15, 21, 15)])),
      ],
  'show': () => [
        _Shape(_rrect(3, 6, 18, 12, 2)),
        _Shape(Path()
          ..moveTo(8, 21)
          ..lineTo(16, 21)
          ..moveTo(9, 3)
          ..lineTo(12, 6)
          ..lineTo(15, 3)),
      ],
  'playlist': () => [
        _Shape(_lines([(4, 6, 16, 6), (4, 12, 16, 12), (4, 18, 11, 18)])),
        _Shape(_poly([(17, 15), (17, 21), (22, 18)], close: true)),
      ],
  'settings': () => [
        _Shape(Path()
          ..moveTo(12.2, 2)
          ..lineTo(11.8, 2)
          ..arcToPoint(const Offset(9.8, 4), radius: const Radius.circular(2), clockwise: false)
          ..lineTo(9.8, 4.2)
          ..arcToPoint(const Offset(8.8, 5.9), radius: const Radius.circular(2))
          ..lineTo(8.4, 6.2)
          ..arcToPoint(const Offset(6.4, 6.2), radius: const Radius.circular(2))
          ..lineTo(6.2, 6.1)
          ..arcToPoint(const Offset(3.5, 6.8), radius: const Radius.circular(2), clockwise: false)
          ..lineTo(3.3, 7.2)
          ..arcToPoint(const Offset(4.0, 9.9), radius: const Radius.circular(2), clockwise: false)
          ..lineTo(4.2, 10.0)
          ..arcToPoint(const Offset(5.2, 11.7), radius: const Radius.circular(2))
          ..lineTo(5.2, 12.3)
          ..arcToPoint(const Offset(4.2, 14.0), radius: const Radius.circular(2))
          ..lineTo(4.0, 14.1)
          ..arcToPoint(const Offset(3.3, 16.8), radius: const Radius.circular(2), clockwise: false)
          ..lineTo(3.5, 17.2)
          ..arcToPoint(const Offset(6.2, 17.9), radius: const Radius.circular(2), clockwise: false)
          ..lineTo(6.4, 17.8)
          ..arcToPoint(const Offset(8.4, 17.8), radius: const Radius.circular(2))
          ..lineTo(8.8, 18.1)
          ..arcToPoint(const Offset(9.8, 19.8), radius: const Radius.circular(2))
          ..lineTo(9.8, 20.0)
          ..arcToPoint(const Offset(11.8, 22.0), radius: const Radius.circular(2), clockwise: false)
          ..lineTo(12.2, 22.0)
          ..arcToPoint(const Offset(14.2, 20.0), radius: const Radius.circular(2), clockwise: false)
          ..lineTo(14.2, 19.8)
          ..arcToPoint(const Offset(15.2, 18.1), radius: const Radius.circular(2))
          ..lineTo(15.6, 17.8)
          ..arcToPoint(const Offset(17.6, 17.8), radius: const Radius.circular(2))
          ..lineTo(17.8, 17.9)
          ..arcToPoint(const Offset(20.5, 17.2), radius: const Radius.circular(2), clockwise: false)
          ..lineTo(20.7, 16.8)
          ..arcToPoint(const Offset(20.0, 14.1), radius: const Radius.circular(2), clockwise: false)
          ..lineTo(19.8, 14.0)
          ..arcToPoint(const Offset(18.8, 12.3), radius: const Radius.circular(2))
          ..lineTo(18.8, 11.7)
          ..arcToPoint(const Offset(19.8, 10.0), radius: const Radius.circular(2))
          ..lineTo(20.0, 9.9)
          ..arcToPoint(const Offset(20.7, 7.2), radius: const Radius.circular(2), clockwise: false)
          ..lineTo(20.5, 6.8)
          ..arcToPoint(const Offset(17.8, 6.1), radius: const Radius.circular(2), clockwise: false)
          ..lineTo(17.6, 6.2)
          ..arcToPoint(const Offset(15.6, 6.2), radius: const Radius.circular(2))
          ..lineTo(15.2, 5.9)
          ..arcToPoint(const Offset(14.2, 4.2), radius: const Radius.circular(2))
          ..lineTo(14.2, 4.0)
          ..arcToPoint(const Offset(12.2, 2.0), radius: const Radius.circular(2), clockwise: false)
          ..close()),
        _Shape(_circle(12, 12, 3)),
      ],
  'play': () => [_Shape(_poly([(7, 4.5), (7, 19.5), (19, 12)], close: true), stroke: false, fill: true)],
  'plus': () => [_Shape(_lines([(12, 5, 12, 19), (5, 12, 19, 12)]))],
  'check': () => [_Shape(_poly([(5, 12.5), (9.5, 17), (19, 7)]))],
  'audio': () => [_Shape(_lines([(4, 10, 4, 14), (8, 7, 8, 17), (12, 4, 12, 20), (16, 8, 16, 16), (20, 11, 20, 13)]))],
  'subtitles': () => [
        _Shape(_rrect(3, 5, 18, 14, 2)),
        _Shape(_lines([(7, 13, 11, 13), (13, 13, 17, 13), (7, 16, 17, 16)])),
      ],
  'version': () => [_Shape(_rrect(4, 4, 16, 12, 2)), _Shape(_lines([(8, 20, 16, 20)]))],
  'more': () => [
        _Shape(_circle(5, 12, 1.4), fill: true),
        _Shape(_circle(12, 12, 1.4), fill: true),
        _Shape(_circle(19, 12, 1.4), fill: true),
      ],
  'restart': () => [
        _Shape(Path()
          ..moveTo(4, 12)
          ..arcToPoint(const Offset(6.3, 6.4), radius: const Radius.circular(8), largeArc: true, clockwise: false)),
        _Shape(_poly([(4, 4), (4, 8), (8, 8)])),
      ],
  'filter': () => [_Shape(_lines([(4, 6, 20, 6), (7, 12, 17, 12), (10, 18, 14, 18)]))],
  'sort': () => [
        _Shape(_lines([(7, 4, 7, 20), (17, 20, 17, 4)])),
        _Shape(_poly([(3, 16), (7, 20), (11, 16)])),
        _Shape(_poly([(13, 8), (17, 4), (21, 8)])),
      ],
  'shuffle': () => [
        _Shape(_poly([(3, 7), (7, 7), (17, 17), (21, 17)])),
        _Shape(_poly([(3, 17), (7, 17), (10, 14)])),
        _Shape(_poly([(14, 10), (17, 7), (21, 7)])),
        _Shape(_poly([(18, 4), (21, 7), (18, 10)])),
        _Shape(_poly([(18, 14), (21, 17), (18, 20)])),
      ],
  'user': () => [
        _Shape(_circle(12, 8, 4)),
        _Shape(Path()
          ..moveTo(4, 21)
          ..cubicTo(5.5, 17, 8.5, 15, 12, 15)
          ..cubicTo(15.5, 15, 18.5, 17, 20, 21)),
      ],
  'server': () => [
        _Shape(_rrect(4, 4, 16, 7, 2)),
        _Shape(_rrect(4, 13, 16, 7, 2)),
        _Shape(_lines([(8, 7.5, 8.01, 7.5), (8, 16.5, 8.01, 16.5)])),
      ],
  'info': () => [_Shape(_circle(12, 12, 9)), _Shape(_lines([(12, 11, 12, 17), (12, 7.5, 12.01, 7.5)]))],
  'warning': () => [
        _Shape(_poly([(12, 3), (2, 20), (22, 20)], close: true)),
        _Shape(_lines([(12, 10, 12, 14), (12, 17, 12.01, 17)])),
      ],
  'lock': () => [
        _Shape(_rrect(5, 11, 14, 10, 2)),
        _Shape(Path()
          ..moveTo(8, 11)
          ..lineTo(8, 7)
          ..arcToPoint(const Offset(16, 7), radius: const Radius.circular(4))
          ..lineTo(16, 11)),
      ],
  'backspace': () => [
        _Shape(_poly([(8, 5), (20, 5), (20, 19), (8, 19), (2, 12)], close: true)),
        _Shape(_lines([(11, 9, 17, 15), (17, 9, 11, 15)])),
      ],
  'space': () => [_Shape(_poly([(4, 10), (4, 14), (20, 14), (20, 10)]))],
  'close': () => [_Shape(_lines([(6, 6, 18, 18), (18, 6, 6, 18)]))],
  // Player control icons.
  'osdPlay': () => [
        _Shape(
          Path()
            ..moveTo(7, 4.5)
            ..lineTo(7, 19.5)
            ..arcToPoint(const Offset(8.5, 20.36), radius: const Radius.circular(1), clockwise: false)
            ..lineTo(21, 12.86)
            ..arcToPoint(const Offset(21, 11.14), radius: const Radius.circular(1), clockwise: false)
            ..lineTo(8.5, 3.64)
            ..arcToPoint(const Offset(7, 4.5), radius: const Radius.circular(1), clockwise: false)
            ..close(),
          stroke: false,
          fill: true,
        ),
      ],
  'osdPause': () => [
        _Shape(_rrect(5.8, 4, 4.9, 16, 1.2), stroke: false, fill: true),
        _Shape(_rrect(13.3, 4, 4.9, 16, 1.2), stroke: false, fill: true),
      ],
  'osdNext': () => [
        _Shape(
          Path()
            ..moveTo(5, 5.5)
            ..lineTo(5, 18.5)
            ..arcToPoint(const Offset(6.53, 19.35), radius: const Radius.circular(1), clockwise: false)
            ..lineTo(16, 13.2)
            ..lineTo(16, 18)
            ..arcToPoint(const Offset(18, 18), radius: const Radius.circular(1), clockwise: false)
            ..lineTo(18, 6)
            ..arcToPoint(const Offset(16, 6), radius: const Radius.circular(1), clockwise: false)
            ..lineTo(16, 10.8)
            ..lineTo(6.53, 4.65)
            ..arcToPoint(const Offset(5, 5.5), radius: const Radius.circular(1), clockwise: false)
            ..close(),
          stroke: false,
          fill: true,
        ),
      ],
  'osdSkip': () => [
        _Shape(
          Path()
            ..moveTo(3, 6.2)
            ..lineTo(3, 17.8)
            ..arcToPoint(const Offset(4.25, 18.46), radius: const Radius.circular(0.8), clockwise: false)
            ..lineTo(12, 13.1)
            ..lineTo(12, 17.8)
            ..arcToPoint(const Offset(13.25, 18.46), radius: const Radius.circular(0.8), clockwise: false)
            ..lineTo(21.45, 12.66)
            ..arcToPoint(const Offset(21.45, 11.34), radius: const Radius.circular(0.8), clockwise: false)
            ..lineTo(13.25, 5.54)
            ..arcToPoint(const Offset(12, 6.2), radius: const Radius.circular(0.8), clockwise: false)
            ..lineTo(12, 10.9)
            ..lineTo(4.25, 5.54)
            ..arcToPoint(const Offset(3, 6.2), radius: const Radius.circular(0.8), clockwise: false)
            ..close(),
          stroke: false,
          fill: true,
        ),
      ],
  'osdAudio': () => [_Shape(_lines([(2.5, 10, 2.5, 14), (6.5, 6.5, 6.5, 17.5), (10.5, 3.5, 10.5, 20.5), (14.5, 8, 14.5, 16), (18.5, 5.5, 18.5, 18.5), (22, 10, 22, 14)]))],
  'osdSubtitles': () => [
        _Shape(_rrect(2.5, 5, 19, 14, 2)),
        _Shape(_lines([(7, 15, 11, 15), (14, 15, 17, 15), (7, 11, 9, 11), (12, 11, 17, 11)])),
      ],
  'osdQuality': () => [
        _Shape(_lines([(12, 14.5, 16, 10)])),
        _Shape(Path()
          ..moveTo(3.4, 19)
          ..arcToPoint(const Offset(20.6, 19), radius: const Radius.circular(10), largeArc: true)),
      ],
  'chevron': () => [_Shape(_poly([(6, 9.5), (12, 14.5), (18, 9.5)]))],
  'chevrons': () => [
        _Shape(_poly([(7, 9), (12, 4), (17, 9)])),
        _Shape(_poly([(7, 15), (12, 20), (17, 15)])),
      ],
};

final _built = <String, List<_Shape>>{};

List<_Shape> _shapes(String name) => _built.putIfAbsent(name, () => _builders[name]?.call() ?? const []);

class OrielIcon extends StatelessWidget {
  const OrielIcon(this.name, {super.key, this.size = 28, this.color, this.strokeWidth = 2});
  final String name;
  final double size;
  final Color? color;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final c = color ?? DefaultTextStyle.of(context).style.color ?? const Color(0xffffffff);
    return SizedBox.square(dimension: size, child: CustomPaint(painter: _IconPainter(_shapes(name), c, strokeWidth)));
  }
}

class _IconPainter extends CustomPainter {
  _IconPainter(this.shapes, this.color, this.strokeWidth);
  final List<_Shape> shapes;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    Paint? stroke, fill;
    for (final s in shapes) {
      if (s.fill) {
        fill ??= Paint()..color = color;
        canvas.drawPath(s.path, fill);
      }
      if (s.stroke) {
        stroke ??= Paint()
          ..style = PaintingStyle.stroke
          ..color = color
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        canvas.drawPath(s.path, stroke);
      }
    }
  }

  @override
  bool shouldRepaint(_IconPainter old) => old.color != color || old.shapes != shapes || old.strokeWidth != strokeWidth;
}

/// The same mark Kodi displays while the app starts.
class Mark extends StatelessWidget {
  const Mark({super.key, required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset('addon/resources/mark.png', scale: 1, width: size, height: size);
}
