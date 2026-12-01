// Blend artwork into the item's colour field at the top and right, then
// cross-fade scenes. Each scene is painted once
// into a 1920×1080 image, so a cross-fade only blends two textures.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' hide Icon, Route, Page, Hero;
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart' hide Row;

import '../servers.dart';
import '../theme.dart';

const _w = 1920, _h = 1080;

/// The painted backdrop's own size, for preloading.
String backdropUrl(String art) => provider().image(art, _w, _h);

// Interpolate the artwork's corner colours across a 16×9 field and scale it
// to the scene, with a one-pixel border of edge colours.
const _fw = 16, _fh = 9;
const _fallback = Corners('1d2338', '2a3352', '0d1018', '121624');
// Dim the colour field to keep white text readable.
const _dim = 0.62;
// Text sits over the left 1180×700 of the scene; a 48×27 copy of the artwork
// is enough to find bright parts behind it.
const _zoneW = 1180, _zoneH = 700, _pw = 48, _ph = 27;
// Highest linear luminance allowed behind text.
const _ceiling = 0.08;
// Artwork opacity across the scene as gradient stops: left to right, and
// bottom to top.
const _fadeX = [(0.0, 0.1), (0.3, 0.3), (0.55, 0.75), (0.75, 1.0)];
const _fadeY = [(0.0, 0.0), (0.3, 0.45), (0.6, 1.0)];

double _fade(List<(double, double)> stops, double t) {
  for (var i = 1; i < stops.length; i++) {
    final (a, av) = stops[i - 1];
    final (b, bv) = stops[i];
    if (t <= b) return av + (bv - av) * math.max(0, t - a) / (b - a);
  }
  return stops.last.$2;
}

List<int> _rgb(String hex) => [for (final i in [0, 2, 4]) int.tryParse(hex.length >= i + 2 ? hex.substring(i, i + 2) : '', radix: 16) ?? 0];

final HttpClient _http = newHttpClient();

Future<ui.Image?> _fetch(String url) async {
  try {
    final bytes = BytesBuilder(copy: false);
    if (url.startsWith('data:')) {
      bytes.add(UriData.parse(url).contentAsBytes());
    } else {
      final r = await (await _http.getUrl(Uri.parse(url))).close();
      if (r.statusCode != 200) {
        await r.drain<void>();
        return null;
      }
      await for (final chunk in r) {
        bytes.add(chunk);
      }
    }
    final codec = await ui.instantiateImageCodec(bytes.takeBytes());
    return (await codec.getNextFrame()).image;
  } catch (e) {
    return null;
  }
}

Future<ui.Image> _field(Corners c) {
  final corners = [c.topLeft, c.topRight, c.bottomRight, c.bottomLeft].map(_rgb).toList();
  final (tl, tr, br, bl) = (corners[0], corners[1], corners[2], corners[3]);
  final px = Uint8List((_fw + 2) * (_fh + 2) * 4);
  for (var y = 0; y < _fh + 2; y++) {
    for (var x = 0; x < _fw + 2; x++) {
      final u = (x - 1).clamp(0, _fw - 1) / (_fw - 1);
      final v = (y - 1).clamp(0, _fh - 1) / (_fh - 1);
      final o = (y * (_fw + 2) + x) * 4;
      for (var k = 0; k < 3; k++) {
        final top = tl[k] * (1 - u) + tr[k] * u;
        final bottom = bl[k] * (1 - u) + br[k] * u;
        px[o + k] = ((top * (1 - v) + bottom * v) * _dim).round();
      }
      px[o + 3] = 255;
    }
  }
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(px, _fw + 2, _fh + 2, ui.PixelFormat.rgba8888, done.complete);
  return done.future;
}

double _lin(double v) {
  final c = v / 255;
  return c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
}

/// 90th-percentile linear luminance of the text zone as the scene draws it:
/// the faded artwork over the dimmed colour field.
Future<double> _measure(String art, Corners colors) async {
  final small = await _fetch(provider().image(art, _pw, _ph));
  if (small == null) return 0.25;
  final data = await small.toByteData();
  final sw = small.width, sh = small.height;
  small.dispose();
  if (data == null) return 0.25;
  final corners = [colors.topLeft, colors.topRight, colors.bottomRight, colors.bottomLeft].map(_rgb).toList();
  final values = <double>[];
  for (var y = 0; y < (_ph * _zoneH / _h).ceil(); y++) {
    for (var x = 0; x < (_pw * _zoneW / _w).ceil(); x++) {
      final u = (x + 0.5) / _pw, v = (y + 0.5) / _ph;
      final alpha = _fade(_fadeX, u) * _fade(_fadeY, 1 - v);
      final sx = (x * sw / _pw).floor().clamp(0, sw - 1), sy = (y * sh / _ph).floor().clamp(0, sh - 1);
      final o = (sy * sw + sx) * 4;
      final c = [
        for (var k = 0; k < 3; k++)
          ((corners[0][k] * (1 - u) + corners[1][k] * u) * (1 - v) + (corners[3][k] * (1 - u) + corners[2][k] * u) * v) * _dim * (1 - alpha) + data.getUint8(o + k) * alpha,
      ];
      values.add(0.2126 * _lin(c[0]) + 0.7152 * _lin(c[1]) + 0.0722 * _lin(c[2]));
    }
  }
  values.sort();
  return values[(values.length * 0.9).floor()];
}

Shader _alphaGradient(Offset from, Offset to, List<(double, double)> stops) => ui.Gradient.linear(
      from,
      to,
      [for (final s in stops) Color.fromARGB((s.$2 * 255).round(), 0, 0, 0)],
      [for (final s in stops) s.$1],
    );

Future<ui.Image> _paintScene(Corners colors, ui.Image? img, double lum) async {
  final field = await _field(colors);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const full = Rect.fromLTWH(0, 0, 1920, 1080);
  canvas.drawImageRect(field, const Rect.fromLTWH(1, 1, _fw * 1.0, _fh * 1.0), full, Paint()..filterQuality = FilterQuality.low);
  if (img != null) {
    canvas.saveLayer(full, Paint());
    canvas.drawImageRect(img, Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()), full, Paint()..filterQuality = FilterQuality.medium);
    canvas.drawRect(full, Paint()
      ..blendMode = BlendMode.dstIn
      ..shader = _alphaGradient(Offset.zero, const Offset(1920, 0), _fadeX));
    canvas.drawRect(full, Paint()
      ..blendMode = BlendMode.dstIn
      ..shader = _alphaGradient(const Offset(0, 1080), Offset.zero, _fadeY));
    canvas.restore();
    // Darken the text side until its bright parts are at the ceiling.
    if (lum > _ceiling) {
      final a = math.min(0.88, 1 - math.pow(_ceiling / lum, 1 / 2.2).toDouble());
      final shade = Color.fromRGBO(0, 0, 0, a);
      canvas.drawRect(full, Paint()
        ..shader = ui.Gradient.linear(Offset.zero, const Offset(1560, 0), [shade, shade, const Color(0x00000000)], [0, _zoneW / 1560, 1]));
    }
  }
  canvas.drawRect(full, Paint()
    ..shader = ui.Gradient.linear(Offset.zero, const Offset(0, 220), const [Color(0xb3000000), Color(0x00000000)]));
  canvas.drawRect(full, Paint()
    ..shader = ui.Gradient.linear(Offset.zero, const Offset(1920, 0), const [Color(0x73000000), Color(0x26000000), Color(0x00000000)], const [0, 0.45, 0.7]));
  final picture = recorder.endRecording();
  final scene = await picture.toImage(_w, _h);
  picture.dispose();
  field.dispose();
  return scene;
}

// The last scenes prepared, keyed by artwork URL (which names its server) and colours.
final _prepared = <String, Future<ui.Image>>{};
const _keep = 2;

String _key(String? url, Corners? c) => '${url ?? ''}|${c == null ? '' : '${c.topLeft}${c.topRight}${c.bottomRight}${c.bottomLeft}'}';

/// Decode, measure and paint a backdrop. A Backdrop given the same artwork
/// and colours next shows it in the same frame.
Future<ui.Image> prepareBackdrop(String? art, Corners? colors) {
  final c = colors ?? _fallback;
  final url = art != null ? backdropUrl(art) : null;
  final key = _key(url, colors);
  final scene = _prepared.remove(key) ??
      () async {
        if (art == null) return _paintScene(c, null, 0);
        final (img, lum) = await (_fetch(url!), _measure(art, c)).wait;
        final s = await _paintScene(c, img, lum);
        img?.dispose();
        return s;
      }();
  _prepared[key] = scene;
  while (_prepared.length > _keep) {
    _prepared.remove(_prepared.keys.first);
  }
  return scene;
}

class Backdrop extends StatefulWidget {
  const Backdrop({super.key, this.art, this.colors});
  final String? art;
  final Corners? colors;

  @override
  State<Backdrop> createState() => _BackdropState();
}

class _BackdropState extends State<Backdrop> {
  final _scenes = <ui.Image?>[null, null];
  var _shown = -1;
  var _showing = '';

  @override
  void initState() {
    super.initState();
    _show();
  }

  @override
  void didUpdateWidget(Backdrop old) {
    super.didUpdateWidget(old);
    _show();
  }

  String? _url(String? art) => art != null && hasProvider ? backdropUrl(art) : null;

  Future<void> _show() async {
    final art = widget.art, colors = widget.colors;
    final key = _key(_url(art), colors);
    if (key == _showing) return;
    _showing = key;
    final image = await prepareBackdrop(_url(art) != null ? art : null, colors);
    if (!mounted || _key(_url(widget.art), widget.colors) != key) return;
    setState(() {
      final next = _shown == 0 ? 1 : 0;
      _scenes[next] = image;
      _shown = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    // A screen below the top doesn't animate: a fade started or running there
    // would show the old scene when the screen returns. Off screen, the scenes
    // switch at once, and fresh opacities replace any fade in progress.
    final live = TickerMode.valuesOf(context).enabled;
    return ColoredBox(
      color: C.bg,
      child: Stack(fit: StackFit.expand, children: [
        for (var i = 0; i < 2; i++)
          AnimatedOpacity(
            key: ValueKey((i, live)),
            opacity: i == _shown ? 1 : 0,
            duration: live ? fadeTime : Duration.zero,
            child: _scenes[i] == null ? const SizedBox.shrink() : RawImage(image: _scenes[i], fit: BoxFit.fill),
          ),
      ]),
    );
  }
}

/// The plain background of root pages without artwork, such as a library's
/// title grid.
class ScreenBg extends StatelessWidget {
  const ScreenBg({super.key});

  static final _image = _paint();

  static ui.Image _paint() {
    const full = Rect.fromLTWH(0, 0, 1920, 1080);
    const gradient = RadialGradient(center: Alignment(-0.6, -1), radius: 1.74, colors: [Color(0xff232a40), Color(0xff10131b), C.bg], stops: [0, 0.55, 1]);
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(full, Paint()..shader = gradient.createShader(full));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(_w, _h);
    picture.dispose();
    return image;
  }

  @override
  Widget build(BuildContext context) => RawImage(image: _image, fit: BoxFit.fill, filterQuality: FilterQuality.low);
}
