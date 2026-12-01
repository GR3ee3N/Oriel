// 24-unit stroke icons for the browse interface. Each
// is SVG markup drawn with round 2-unit strokes in the current colour.

import 'package:flutter/widgets.dart';

const _paths = {
  'search': '<circle cx="11" cy="11" r="7"/><path d="m20 20-4-4"/>',
  'home': '<path d="M4 11 12 4l8 7"/><path d="M6 9.5V20h12V9.5"/>',
  'watchlist': '<path d="M7 4h10v16l-5-4-5 4z"/>',
  'watchlistOn': '<path d="M7 4h10v16l-5-4-5 4z" fill="currentColor"/>',
  'movie': '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M3 9h18M8 5v4M16 5v4M8 15v4M16 15v4M3 15h18"/>',
  'show': '<rect x="3" y="6" width="18" height="12" rx="2"/><path d="M8 21h8M9 3l3 3 3-3"/>',
  'playlist': '<path d="M4 6h12M4 12h12M4 18h7M17 15v6l5-3z"/>',
  'settings':
      '<path d="M12.2 2h-.4a2 2 0 0 0-2 2v.2a2 2 0 0 1-1 1.7l-.4.3a2 2 0 0 1-2 0l-.2-.1a2 2 0 0 0-2.7.7l-.2.4a2 2 0 0 0 .7 2.7l.2.1a2 2 0 0 1 1 1.7v.6a2 2 0 0 1-1 1.7l-.2.1a2 2 0 0 0-.7 2.7l.2.4a2 2 0 0 0 2.7.7l.2-.1a2 2 0 0 1 2 0l.4.3a2 2 0 0 1 1 1.7v.2a2 2 0 0 0 2 2h.4a2 2 0 0 0 2-2v-.2a2 2 0 0 1 1-1.7l.4-.3a2 2 0 0 1 2 0l.2.1a2 2 0 0 0 2.7-.7l.2-.4a2 2 0 0 0-.7-2.7l-.2-.1a2 2 0 0 1-1-1.7v-.6a2 2 0 0 1 1-1.7l.2-.1a2 2 0 0 0 .7-2.7l-.2-.4a2 2 0 0 0-2.7-.7l-.2.1a2 2 0 0 1-2 0l-.4-.3a2 2 0 0 1-1-1.7V4a2 2 0 0 0-2-2z"/><circle cx="12" cy="12" r="3"/>',
  'play': '<path d="M7 4.5v15l12-7.5z" fill="currentColor" stroke="none"/>',
  'plus': '<path d="M12 5v14M5 12h14"/>',
  'check': '<path d="m5 12.5 4.5 4.5L19 7"/>',
  'audio': '<path d="M4 10v4M8 7v10M12 4v16M16 8v8M20 11v2"/>',
  'subtitles': '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M7 13h4M13 13h4M7 16h10"/>',
  'version': '<rect x="4" y="4" width="16" height="12" rx="2"/><path d="M8 20h8"/>',
  'more': '<circle cx="5" cy="12" r="1.4" fill="currentColor"/><circle cx="12" cy="12" r="1.4" fill="currentColor"/><circle cx="19" cy="12" r="1.4" fill="currentColor"/>',
  'restart': '<path d="M4 12a8 8 0 1 0 2.3-5.6"/><path d="M4 4v4h4"/>',
  'filter': '<path d="M4 6h16M7 12h10M10 18h4"/>',
  'sort': '<path d="M7 4v16M3 16l4 4 4-4M17 20V4M13 8l4-4 4 4"/>',
  'shuffle': '<path d="M3 7h4l10 10h4M3 17h4l3-3M14 10l3-3h4M18 4l3 3-3 3M18 14l3 3-3 3"/>',
  'user': '<circle cx="12" cy="8" r="4"/><path d="M4 21c1.5-4 4.5-6 8-6s6.5 2 8 6"/>',
  'server': '<rect x="4" y="4" width="16" height="7" rx="2"/><rect x="4" y="13" width="16" height="7" rx="2"/><path d="M8 7.5h.01M8 16.5h.01"/>',
  'info': '<circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5h.01"/>',
  'warning': '<path d="M12 3 2 20h20z"/><path d="M12 10v4M12 17h.01"/>',
  'lock': '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
  'backspace': '<path d="M8 5h12v14H8l-6-7z"/><path d="m11 9 6 6M17 9l-6 6"/>',
  'space': '<path d="M4 10v4h16v-4"/>',
  'close': '<path d="M6 6l12 12M18 6 6 18"/>',
};

/// Library icon: film strip for movies, screen for shows.
String libraryIcon(String type) => type == 'movie' ? 'movie' : 'show';

class _Shape {
  _Shape(this.path, {required this.stroke, required this.fill});
  final Path path;
  final bool stroke, fill;
}

final _parsed = <String, List<_Shape>>{};

List<_Shape> _shapes(String markup) => _parsed.putIfAbsent(markup, () {
      final out = <_Shape>[];
      for (final m in RegExp(r'<(\w+)([^>]*)/>').allMatches(markup)) {
        final attrs = {for (final a in RegExp(r'([\w-]+)="([^"]*)"').allMatches(m[2]!)) a[1]!: a[2]!};
        double n(String k) => double.tryParse(attrs[k] ?? '') ?? 0;
        final path = switch (m[1]) {
          'circle' => Path()..addOval(Rect.fromCircle(center: Offset(n('cx'), n('cy')), radius: n('r'))),
          'rect' => Path()..addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(n('x'), n('y'), n('width'), n('height')), Radius.circular(n('rx')))),
          _ => parsePath(attrs['d'] ?? ''),
        };
        out.add(_Shape(path, stroke: attrs['stroke'] != 'none', fill: attrs['fill'] == 'currentColor'));
      }
      return out;
    });

/// Path data with the commands Oriel's icons use: M L H V C S Q A Z, each
/// absolute or relative.
Path parsePath(String d) {
  final path = Path();
  final tokens = RegExp(r'[MmLlHhVvCcSsQqAaZz]|-?(?:\d+\.?\d*|\.\d+)(?:e-?\d+)?').allMatches(d).map((m) => m[0]!).toList();
  var i = 0;
  var cmd = '';
  var x = 0.0, y = 0.0, sx = 0.0, sy = 0.0, cx = 0.0, cy = 0.0;
  double num() => double.parse(tokens[i++]);
  bool isCmd(String s) => RegExp(r'^[A-Za-z]$').hasMatch(s);
  while (i < tokens.length) {
    if (isCmd(tokens[i])) cmd = tokens[i++];
    final rel = cmd == cmd.toLowerCase();
    final ox = rel ? x : 0.0, oy = rel ? y : 0.0;
    switch (cmd.toUpperCase()) {
      case 'M':
        x = ox + num();
        y = oy + num();
        path.moveTo(x, y);
        sx = x;
        sy = y;
        cmd = rel ? 'l' : 'L';
      case 'L':
        x = ox + num();
        y = oy + num();
        path.lineTo(x, y);
      case 'H':
        x = ox + num();
        path.lineTo(x, y);
      case 'V':
        y = oy + num();
        path.lineTo(x, y);
      case 'C':
        final x1 = ox + num(), y1 = oy + num();
        cx = ox + num();
        cy = oy + num();
        x = ox + num();
        y = oy + num();
        path.cubicTo(x1, y1, cx, cy, x, y);
      case 'S':
        final x1 = 2 * x - cx, y1 = 2 * y - cy;
        cx = ox + num();
        cy = oy + num();
        x = ox + num();
        y = oy + num();
        path.cubicTo(x1, y1, cx, cy, x, y);
      case 'Q':
        cx = ox + num();
        cy = oy + num();
        x = ox + num();
        y = oy + num();
        path.quadraticBezierTo(cx, cy, x, y);
      case 'A':
        final rx = num(), ry = num(), rotation = num();
        final large = num() != 0, sweep = num() != 0;
        x = ox + num();
        y = oy + num();
        path.arcToPoint(Offset(x, y), radius: Radius.elliptical(rx, ry), rotation: rotation, largeArc: large, clockwise: sweep);
      case 'Z':
        path.close();
        x = sx;
        y = sy;
      default:
        i++;
    }
    if (!'CcSs'.contains(cmd)) {
      cx = x;
      cy = y;
    }
  }
  return path;
}

class Icon extends StatelessWidget {
  const Icon(this.name, {super.key, this.size = 28, this.color, this.strokeWidth = 2});
  final String name;
  final double size;
  final Color? color;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final c = color ?? DefaultTextStyle.of(context).style.color ?? const Color(0xffffffff);
    return SizedBox.square(dimension: size, child: CustomPaint(painter: _IconPainter(_shapes(_paths[name] ?? ''), c, strokeWidth)));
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
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..color = color
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = color;
    for (final s in shapes) {
      if (s.fill) canvas.drawPath(s.path, fill);
      if (s.stroke) canvas.drawPath(s.path, stroke);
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
