// Decoding images ahead of showing them & drawing rounded cover images with
// an ImageShader.

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

final _inline = <String, MemoryImage>{};

/// A server image by URL. A data URL, such as Cupola's blur drawn from a
/// ThumbHash, is decoded in place; the same URL gives the same provider, so
/// the image cache finds it.
ImageProvider netImage(String url) {
  if (!url.startsWith('data:')) return NetworkImage(url);
  if (_inline.length > 500) _inline.clear();
  return _inline[url] ??= MemoryImage(UriData.parse(url).contentAsBytes());
}

/// Load and decode [url] into the image cache, where Image finds it through [netImage].
/// Completes on success and on failure.
Future<void> preload(String url) {
  final done = Completer<void>();
  final stream = netImage(url).resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  void finish() {
    if (!done.isCompleted) done.complete();
    scheduleMicrotask(() => stream.removeListener(listener));
  }

  listener = ImageStreamListener((_, _) => finish(), onError: (_, _) => finish());
  stream.addListener(listener);
  return done.future;
}

/// [future]'s value, or null once [ms] pass.
Future<T?> within<T>(Future<T> future, int ms) => Future.any<T?>([future, Future.delayed(Duration(milliseconds: ms), () => null)]);

void afterFrame(VoidCallback f) => WidgetsBinding.instance.addPostFrameCallback((_) => f());

/// A BoxFit.cover network image drawn into a rounded rectangle in one pass
/// with an ImageShader.
class RoundedNetImage extends StatefulWidget {
  const RoundedNetImage(
    this.url, {
    super.key,
    required this.radius,
    this.opacity = 1,
    this.fallback = const SizedBox.shrink(),
  });

  final String? url;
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
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(RoundedNetImage old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _resolve();
  }

  @override
  void dispose() {
    _unsubscribe();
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
    final url = widget.url;
    if (url == null) {
      _info?.dispose();
      _info = null;
      _failed = false;
      return;
    }
    _failed = false;
    final stream = netImage(url).resolve(ImageConfiguration.empty);
    _stream = stream;
    final listener = ImageStreamListener(
      (info, sync) {
        final prev = _info;
        _info = info;
        _failed = false;
        prev?.dispose();
        if (!sync && mounted) setState(() {});
      },
      onError: (_, _) {
        final prev = _info;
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
    if (widget.url == null || _failed) return widget.fallback;
    if (image == null) return const SizedBox.expand();
    return CustomPaint(
      painter: _RoundedImagePainter(image, widget.radius, widget.opacity),
      size: Size.infinite,
    );
  }
}

class _RoundedImagePainter extends CustomPainter {
  _RoundedImagePainter(this.image, this.radius, this.opacity);
  final ui.Image image;
  final double radius;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    final iw = image.width.toDouble();
    final ih = image.height.toDouble();
    if (iw <= 0 || ih <= 0 || size.isEmpty) return;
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
    final paint = Paint()
      ..shader = ui.ImageShader(image, TileMode.clamp, TileMode.clamp, matrix, filterQuality: FilterQuality.medium);
    if (opacity < 1) {
      paint.color = Color.fromRGBO(0, 0, 0, opacity);
    }
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)), paint);
  }

  @override
  bool shouldRepaint(_RoundedImagePainter old) => old.image != image || old.radius != radius || old.opacity != opacity;
}
