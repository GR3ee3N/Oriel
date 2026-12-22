// Decoding images ahead of showing them & drawing rounded cover images with
// an ImageShader.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:oriel_media/oriel_media.dart';

/// An [ImageProvider] for a server image: network URL (with optional headers)
/// or raw RGBA pixels decoded locally.
ImageProvider imageProvider(ImageSource source) => switch (source) {
      UrlImage(blur: true) => _BlurredUrlImageProvider(source),
      UrlImage(:final url, :final headers) => NetworkImage(url, headers: headers),
      RgbaImage() => _RgbaImageProvider(source),
      LazyRgbaImage() => _LazyRgbaImageProvider(source),
    };

class _BlurredUrlImageProvider extends ImageProvider<_BlurredUrlImageProvider> {
  const _BlurredUrlImageProvider(this.source);
  final UrlImage source;

  static const _maxWidth = 160;
  static const _sigma = 7.5;

  @override
  Future<_BlurredUrlImageProvider> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_BlurredUrlImageProvider key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_load(decode));

  Future<ImageInfo> _load(ImageDecoderCallback decode) async {
    final base = NetworkImage(source.url, headers: source.headers);
    final baseKey = await base.obtainKey(ImageConfiguration.empty);
    final completer = base.loadImage(baseKey, decode);
    final got = Completer<ImageInfo>();
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!got.isCompleted) {
          got.complete(info);
        } else {
          info.dispose();
        }
      },
      onError: (e, s) {
        if (!got.isCompleted) got.completeError(e, s);
      },
    );
    completer.addListener(listener);
    final raw = await got.future.whenComplete(() => completer.removeListener(listener));
    try {
      final src = raw.image;
      final scale = src.width > _maxWidth ? _maxWidth / src.width : 1.0;
      final w = math.max(1, (src.width * scale).round());
      final h = math.max(1, (src.height * scale).round());
      final sigma = _sigma * (w / _maxWidth);
      final recorder = ui.PictureRecorder();
      final bounds = ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
      final canvas = ui.Canvas(recorder, bounds);
      final srcRect = ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble());
      final paint = ui.Paint()
        ..filterQuality = ui.FilterQuality.medium
        ..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.clamp);
      canvas.clipRect(bounds);
      canvas.drawImageRect(src, srcRect, bounds, paint);
      final picture = recorder.endRecording();
      try {
        final blurred = await picture.toImage(w, h);
        return ImageInfo(image: blurred);
      } finally {
        picture.dispose();
      }
    } finally {
      raw.dispose();
    }
  }

  @override
  bool operator ==(Object other) => other is _BlurredUrlImageProvider && other.source == source;

  @override
  int get hashCode => source.hashCode;
}

/// A plain network image URL, e.g. for profile avatars and trickplay sheets.
ImageProvider netImage(String url, {Map<String, String>? headers}) => NetworkImage(url, headers: headers);

Future<ImageInfo> _decodeRgba(Uint8List rgba, int width, int height) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
  final descriptor = ui.ImageDescriptor.raw(buffer, width: width, height: height, pixelFormat: ui.PixelFormat.rgba8888);
  try {
    final codec = await descriptor.instantiateCodec();
    try {
      final frame = await codec.getNextFrame();
      return ImageInfo(image: frame.image);
    } finally {
      codec.dispose();
    }
  } finally {
    descriptor.dispose();
    buffer.dispose();
  }
}

class _RgbaImageProvider extends ImageProvider<_RgbaImageProvider> {
  const _RgbaImageProvider(this.source);
  final RgbaImage source;

  @override
  Future<_RgbaImageProvider> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_RgbaImageProvider key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_decodeRgba(source.rgba, source.width, source.height));

  @override
  bool operator ==(Object other) => other is _RgbaImageProvider && other.source == source;

  @override
  int get hashCode => source.hashCode;
}

class _LazyRgbaImageProvider extends ImageProvider<_LazyRgbaImageProvider> {
  const _LazyRgbaImageProvider(this.source);
  final LazyRgbaImage source;

  @override
  Future<_LazyRgbaImageProvider> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_LazyRgbaImageProvider key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_load());

  Future<ImageInfo> _load() async {
    final decoded = source.decode();
    if (decoded == null) throw StateError('invalid image data');
    return _decodeRgba(decoded.rgba, decoded.width, decoded.height);
  }

  @override
  bool operator ==(Object other) => other is _LazyRgbaImageProvider && other.source == source;

  @override
  int get hashCode => source.hashCode;
}

/// Load and decode [source] into the image cache, where Image finds it through [imageProvider].
/// Completes on success and on failure.
Future<void> preload(ImageSource source) {
  final done = Completer<void>();
  final stream = imageProvider(source).resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  void finish([ImageInfo? info]) {
    info?.dispose();
    if (!done.isCompleted) done.complete();
    scheduleMicrotask(() => stream.removeListener(listener));
  }

  listener = ImageStreamListener((info, _) => finish(info), onError: (_, _) => finish());
  stream.addListener(listener);
  return done.future;
}

/// [future]'s value, or null once [ms] pass or [future] fails.
Future<T?> within<T>(Future<T> future, int ms) =>
    future.then<T?>((v) => v, onError: (Object _, StackTrace _) => null).timeout(Duration(milliseconds: ms), onTimeout: () => null);

/// A BoxFit.cover network image drawn into a rounded rectangle in one pass
/// with an ImageShader.
class RoundedNetImage extends StatefulWidget {
  const RoundedNetImage(
    this.source, {
    super.key,
    required this.radius,
    this.opacity = 1,
    this.fallback = const SizedBox.shrink(),
  });

  final ImageSource? source;
  final double radius;
  final double opacity;
  final Widget fallback;

  @override
  State<RoundedNetImage> createState() => _RoundedNetImageState();
}

class _RoundedNetImageState extends State<RoundedNetImage> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageInfo? _info;
  final _shader = _ShaderCache();
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(RoundedNetImage old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) _resolve();
  }

  @override
  void dispose() {
    _unsubscribe();
    _shader.dispose();
    _info?.dispose();
    _info = null;
    super.dispose();
  }

  void _unsubscribe() {
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    _stream = null;
    _listener = null;
  }

  void _resolve() {
    _unsubscribe();
    _shader.dispose();
    _info?.dispose();
    _info = null;
    _failed = false;
    final source = widget.source;
    if (source == null) return;
    final stream = imageProvider(source).resolve(ImageConfiguration.empty);
    _stream = stream;
    final listener = ImageStreamListener(
      (info, sync) {
        final prev = _info;
        _shader.dispose();
        _info = info;
        _failed = false;
        prev?.dispose();
        if (!sync && mounted) setState(() {});
      },
      onError: (_, _) {
        final prev = _info;
        _shader.dispose();
        _info = null;
        _failed = true;
        prev?.dispose();
        if (mounted) setState(() {});
      },
    );
    _listener = listener;
    stream.addListener(listener);
  }

  @override
  Widget build(BuildContext context) {
    final image = _info?.image;
    if (widget.source == null || _failed) return widget.fallback;
    if (image == null) return const SizedBox.expand();
    return CustomPaint(
      painter: _RoundedImagePainter(image, _shader, widget.radius, widget.opacity),
      size: Size.infinite,
    );
  }
}

class _ShaderCache {
  ui.Image? _image;
  Size? _size;
  ui.ImageShader? _shader;

  ui.ImageShader get(ui.Image image, Size size) {
    if (identical(_image, image) && _size == size && _shader != null) {
      return _shader!;
    }
    dispose();
    final iw = image.width.toDouble();
    final ih = image.height.toDouble();
    final scale = math.max(size.width / iw, size.height / ih);
    final dx = (size.width - iw * scale) * 0.5;
    final dy = (size.height - ih * scale) * 0.5;
    final matrix = Float64List(16)
      ..[0] = scale
      ..[5] = scale
      ..[10] = 1
      ..[12] = dx
      ..[13] = dy
      ..[15] = 1;
    _image = image;
    _size = size;
    return _shader = ui.ImageShader(image, TileMode.clamp, TileMode.clamp, matrix, filterQuality: FilterQuality.medium);
  }

  void dispose() {
    _shader?.dispose();
    _shader = null;
    _image = null;
    _size = null;
  }
}

class _RoundedImagePainter extends CustomPainter {
  _RoundedImagePainter(this.image, this.cache, this.radius, this.opacity);
  final ui.Image image;
  final _ShaderCache cache;
  final double radius;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (image.width <= 0 || image.height <= 0 || size.isEmpty) return;
    final paint = Paint()..shader = cache.get(image, size);
    if (opacity < 1) {
      paint.color = Color.fromRGBO(0, 0, 0, opacity);
    }
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)), paint);
  }

  @override
  bool shouldRepaint(_RoundedImagePainter old) => old.image != image || old.radius != radius || old.opacity != opacity;
}
