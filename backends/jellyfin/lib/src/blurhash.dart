// An image's four corner colours from its BlurHash (https://blurha.sh), for
// the backdrop's gradient. A BlurHash is a grid of cosine components; at a
// corner each one's basis is 1 or -1, so a corner's colour is their signed sum.

import 'dart:math' as math;

import 'package:oriel_media/oriel_media.dart';

const _digits = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#\$%*+,-.:;=?@[]^_{|}~';

int _base83(String s) {
  var v = 0;
  for (var i = 0; i < s.length; i++) {
    final d = _digits.indexOf(s[i]);
    if (d < 0) return -1;
    v = v * 83 + d;
  }
  return v;
}

double _linear(int v) {
  final x = v / 255;
  return x <= 0.04045 ? x / 12.92 : math.pow((x + 0.055) / 1.055, 2.4).toDouble();
}

int _srgb(double v) {
  final x = v.clamp(0.0, 1.0);
  return ((x <= 0.0031308 ? x * 12.92 : 1.055 * math.pow(x, 1 / 2.4) - 0.055) * 255).round();
}

double _signedSquare(double v) => v.sign * v * v;

Corners? corners(String? hash) {
  if (hash == null || hash.length < 6) return null;
  final size = _base83(hash[0]);
  if (size < 0) return null;
  final nx = size % 9 + 1, ny = size ~/ 9 + 1;
  if (hash.length != 4 + 2 * nx * ny) return null;
  final maxAcRaw = _base83(hash[1]);
  if (maxAcRaw < 0) return null;
  final maxAc = (maxAcRaw + 1) / 166;
  final dc = _base83(hash.substring(2, 6));
  if (dc < 0) return null;
  final components = [
    [_linear(dc >> 16), _linear((dc >> 8) & 255), _linear(dc & 255)],
  ];
  for (var i = 1; i < nx * ny; i++) {
    final v = _base83(hash.substring(4 + i * 2, 6 + i * 2));
    if (v < 0) return null;
    components.add([v ~/ 361, (v ~/ 19) % 19, v % 19].map((q) => _signedSquare((q - 9) / 9) * maxAc).toList());
  }
  int at(bool right, bool bottom) {
    final rgb = [0.0, 0.0, 0.0];
    for (var n = 0; n < components.length; n++) {
      final i = n % nx, j = n ~/ nx;
      final basis = (right && i.isOdd ? -1 : 1) * (bottom && j.isOdd ? -1 : 1);
      for (var k = 0; k < 3; k++) {
        rgb[k] += components[n][k] * basis;
      }
    }
    return (_srgb(rgb[0]) << 16) | (_srgb(rgb[1]) << 8) | _srgb(rgb[2]);
  }

  return Corners(at(false, false), at(true, false), at(true, true), at(false, true));
}
