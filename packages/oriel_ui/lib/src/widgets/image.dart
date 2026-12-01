// Decoding images ahead of showing them.

import 'dart:async';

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
