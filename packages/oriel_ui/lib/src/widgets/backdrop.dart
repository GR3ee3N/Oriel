// Blend artwork into the item's colour field at the top and right, then
// cross-fade scenes. Each scene is painted once in a single shader pass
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
ImageSource? backdropSource(ArtRef art) => provider().image(art, _w, _h);

const _fallback = Corners(0x1d2338, 0x2a3352, 0x0d1018, 0x121624);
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

List<int> _rgb(int c) => [(c >> 16) & 0xff, (c >> 8) & 0xff, c & 0xff];

final HttpClient _http = newHttpClient();

Future<Uint8List?> _fetchBytes(UrlImage source) async {
  try {
    return await runHttp(_http, 'GET', Uri.parse(source.url), const Duration(seconds: 15), (req) async {
      source.headers?.forEach(req.headers.set);
      final r = await req.close();
      if (r.statusCode != 200) {
        await r.drain<void>();
        return null;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in r) {
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    });
  } catch (_) {
    return null;
  }
}

Future<ui.Image?> _decode(Uint8List bytes, {int? width, int? height}) async {
  ui.Codec? codec;
  try {
    codec = await ui.instantiateImageCodec(bytes, targetWidth: width, targetHeight: height);
    return (await codec.getNextFrame()).image;
  } catch (_) {
    return null;
  } finally {
    codec?.dispose();
  }
}

Future<ui.FragmentProgram?>? _program;
Future<ui.Image>? _blank;

Future<ui.FragmentProgram?> _backdropProgram() => _program ??= ui.FragmentProgram.fromAsset('packages/oriel_ui/shaders/backdrop.frag')
    .then<ui.FragmentProgram?>((p) => p)
    .catchError((Object _) => null);

Future<ui.Image> _blankImage() {
  return _blank ??= () {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(Uint8List.fromList(const [0, 0, 0, 255]), 1, 1, ui.PixelFormat.rgba8888, done.complete);
    return done.future;
  }();
}

double _lin(double v) {
  final c = v / 255;
  return c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
}

/// 90th-percentile linear luminance of the text zone as the scene draws it:
/// the faded artwork over the dimmed colour field.
Future<double> _measure(ui.Image? small, Corners colors) async {
  if (small == null) return 0.25;
  final ByteData? data;
  final int sw, sh;
  try {
    sw = small.width;
    sh = small.height;
    data = await small.toByteData();
  } finally {
    small.dispose();
  }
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

Future<ui.Image> _field(Corners c) {
  const fw = 16, fh = 9;
  final corners = [c.topLeft, c.topRight, c.bottomRight, c.bottomLeft].map(_rgb).toList();
  final (tl, tr, br, bl) = (corners[0], corners[1], corners[2], corners[3]);
  final px = Uint8List((fw + 2) * (fh + 2) * 4);
  for (var y = 0; y < fh + 2; y++) {
    for (var x = 0; x < fw + 2; x++) {
      final u = (x - 1).clamp(0, fw - 1) / (fw - 1);
      final v = (y - 1).clamp(0, fh - 1) / (fh - 1);
      final o = (y * (fw + 2) + x) * 4;
      for (var k = 0; k < 3; k++) {
        final top = tl[k] * (1 - u) + tr[k] * u;
        final bottom = bl[k] * (1 - u) + br[k] * u;
        px[o + k] = ((top * (1 - v) + bottom * v) * _dim).round();
      }
      px[o + 3] = 255;
    }
  }
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(px, fw + 2, fh + 2, ui.PixelFormat.rgba8888, done.complete);
  return done.future;
}

Future<ui.Image> _paintScene(Corners colors, ui.Image? img, double lum) async {
  final program = await _backdropProgram();
  if (program != null) {
    final sampler = img ?? await _blankImage();
    final shader = program.fragmentShader();
    final tl = _rgb(colors.topLeft);
    final tr = _rgb(colors.topRight);
    final br = _rgb(colors.bottomRight);
    final bl = _rgb(colors.bottomLeft);
    final darken = img != null && lum > _ceiling ? math.min(0.88, 1 - math.pow(_ceiling / lum, 1 / 2.2).toDouble()) : 0.0;
    var i = 0;
    shader.setFloat(i++, _w.toDouble());
    shader.setFloat(i++, _h.toDouble());
    for (final c in [tl, tr, br, bl]) {
      shader.setFloat(i++, c[0] / 255);
      shader.setFloat(i++, c[1] / 255);
      shader.setFloat(i++, c[2] / 255);
    }
    shader.setFloat(i++, img != null ? 1.0 : 0.0);
    shader.setFloat(i++, darken);
    shader.setImageSampler(0, sampler);

    final recorder = ui.PictureRecorder();
    const full = Rect.fromLTWH(0, 0, 1920, 1080);
    Canvas(recorder).drawRect(full, Paint()..shader = shader);
    final picture = recorder.endRecording();
    final scene = await picture.toImage(_w, _h);
    picture.dispose();
    shader.dispose();
    return scene;
  }
  // Fallback when shader assets are unavailable (e.g. headless unit tests).
  final field = await _field(colors);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const full = Rect.fromLTWH(0, 0, 1920, 1080);
  canvas.drawImageRect(field, const Rect.fromLTWH(1, 1, 16, 9), full, Paint()..filterQuality = FilterQuality.low);
  final picture = recorder.endRecording();
  final scene = await picture.toImage(_w, _h);
  picture.dispose();
  field.dispose();
  return scene;
}

// The last scenes prepared, keyed by artwork URL (which names its server) and colours.
final _prepared = <String, Future<ui.Image>>{};
const _keep = 2;

String _key(ImageSource? source, Corners? c) => '${source?.cacheKey ?? ''}|${c == null ? '' : '${c.topLeft},${c.topRight},${c.bottomRight},${c.bottomLeft}'}';

Future<ui.Image> _ensureScene(ArtRef? art, Corners? colors) {
  final c = colors ?? _fallback;
  final source = art != null ? backdropSource(art) : null;
  final key = _key(source, colors);
  final scene = _prepared.remove(key) ??
      () async {
        if (source is! UrlImage) return _paintScene(c, null, 0);
        final bytes = await _fetchBytes(source);
        if (bytes == null) return _paintScene(c, null, 0);
        final (img, small) = await (_decode(bytes), _decode(bytes, width: _pw, height: _ph)).wait;
        final lum = await _measure(small, c);
        final s = await _paintScene(c, img, lum);
        img?.dispose();
        return s;
      }();
  _prepared[key] = scene;
  return scene;
}

void _evict() {
  while (_prepared.length > _keep) {
    final evicted = _prepared.remove(_prepared.keys.first)!;
    evicted.then((img) => img.dispose(), onError: (_) {});
  }
}

/// Decode, measure and paint a backdrop. A Backdrop given the same artwork
/// and colours next shows it in the same frame.
Future<void> prepareBackdrop(ArtRef? art, Corners? colors) {
  final scene = _ensureScene(art, colors);
  _evict();
  return scene.then((_) {});
}

Future<ui.Image> _acquireBackdrop(ArtRef? art, Corners? colors) {
  final scene = _ensureScene(art, colors);
  // Register clone before eviction so the cache's dispose runs after it.
  final copy = scene.then((img) => img.clone());
  _evict();
  return copy;
}

class Backdrop extends StatefulWidget {
  const Backdrop({super.key, this.art, this.colors});
  final ArtRef? art;
  final Corners? colors;

  @override
  State<Backdrop> createState() => _BackdropState();
}

class _BackdropState extends State<Backdrop> with TickerProviderStateMixin {
  final _scenes = <ui.Image?>[null, null];
  final _pendingDispose = <ui.Image>[];
  late final _opacities = [
    AnimationController(vsync: this, value: 0),
    AnimationController(vsync: this, value: 0),
  ];
  var _shown = -1;
  var _showing = '';
  bool _live = true;
  AppThemeData _theme = AppTheme.fallback;

  @override
  void initState() {
    super.initState();
    _show();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _theme = AppTheme.of(context);
    final live = TickerMode.valuesOf(context).enabled;
    if (live != _live) {
      _live = live;
      if (!live) _snap();
    }
  }

  @override
  void didUpdateWidget(Backdrop old) {
    super.didUpdateWidget(old);
    _show();
  }

  @override
  void dispose() {
    for (final c in _opacities) {
      c.dispose();
    }
    for (final s in _scenes) {
      s?.dispose();
    }
    for (final s in _pendingDispose) {
      s.dispose();
    }
    _pendingDispose.clear();
    super.dispose();
  }

  void _snap() {
    for (var i = 0; i < 2; i++) {
      _opacities[i].value = i == _shown ? 1 : 0;
    }
  }

  ImageSource? _source(ArtRef? art) => art != null && hasProvider ? backdropSource(art) : null;

  Future<void> _show() async {
    final art = widget.art, colors = widget.colors;
    final key = _key(_source(art), colors);
    if (key == _showing) return;
    _showing = key;
    final copy = await _acquireBackdrop(_source(art) != null ? art : null, colors);
    if (!mounted || _key(_source(widget.art), widget.colors) != key) {
      copy.dispose();
      return;
    }
    final next = _shown == 0 ? 1 : 0;
    final prev = _scenes[next];
    setState(() {
      _scenes[next] = copy;
      _shown = next;
    });
    if (prev != null) {
      _pendingDispose.add(prev);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pendingDispose.remove(prev)) prev.dispose();
      });
    }
    if (!_live || _theme.fadeTime == Duration.zero) {
      _snap();
    } else {
      final d = _theme.fadeTime;
      for (var i = 0; i < 2; i++) {
        _opacities[i].animateTo(i == _shown ? 1 : 0, duration: d);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: C.bg,
      child: Stack(fit: StackFit.expand, children: [
        for (var i = 0; i < 2; i++)
          if (_scenes[i] != null)
            RawImage(
              image: _scenes[i],
              fit: BoxFit.fill,
              opacity: _opacities[i],
            ),
      ]),
    );
  }
}

/// The plain background of root pages without artwork, such as a library's
/// title grid.
class ScreenBg extends StatelessWidget {
  const ScreenBg({super.key});

  // A smooth 3-stop radial gradient upscales cleanly from 320×180 with bilinear filtering.
  static const _sw = 320, _sh = 180;
  static final _image = _paint();

  static ui.Image _paint() {
    const full = Rect.fromLTWH(0, 0, _sw * 1.0, _sh * 1.0);
    const gradient = RadialGradient(center: Alignment(-0.6, -1), radius: 1.74, colors: [Color(0xff232a40), Color(0xff10131b), C.bg], stops: [0, 0.55, 1]);
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(full, Paint()..shader = gradient.createShader(full));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(_sw, _sh);
    picture.dispose();
    return image;
  }

  @override
  Widget build(BuildContext context) => RawImage(image: _image, fit: BoxFit.fill, filterQuality: FilterQuality.low);
}
