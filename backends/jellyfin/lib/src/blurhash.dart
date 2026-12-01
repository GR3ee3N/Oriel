// An image's four corner colours from its BlurHash (https://blurha.sh), for
// the backdrop's gradient. A BlurHash is a grid of cosine components; at a
// corner each one's basis is 1 or -1, so a corner's colour is their signed sum.

import 'dart:math' as math;

import 'package:oriel_media/oriel_media.dart';

const _digits = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#\$%*+,-.:;=?@[]^_{|}~';

int _base83(String s) => s.split('').fold(0, (v, c) => v * 83 + _digits.indexOf(c));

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
  final nx = size % 9 + 1, ny = size ~/ 9 + 1;
  if (hash.length != 4 + 2 * nx * ny) return null;
  final maxAc = (_base83(hash[1]) + 1) / 166;
  final dc = _base83(hash.substring(2, 6));
  final components = [
    [_linear(dc >> 16), _linear((dc >> 8) & 255), _linear(dc & 255)],
  ];
  for (var i = 1; i < nx * ny; i++) {
    final v = _base83(hash.substring(4 + i * 2, 6 + i * 2));
    components.add([v ~/ 361, (v ~/ 19) % 19, v % 19].map((q) => _signedSquare((q - 9) / 9) * maxAc).toList());
  }
  String at(bool right, bool bottom) {
    final rgb = [0.0, 0.0, 0.0];
    for (var n = 0; n < components.length; n++) {
      final i = n % nx, j = n ~/ nx;
      final basis = (right && i.isOdd ? -1 : 1) * (bottom && j.isOdd ? -1 : 1);
      for (var k = 0; k < 3; k++) {
        rgb[k] += components[n][k] * basis;
      }
    }
    return rgb.map((v) => _srgb(v).toRadixString(16).padLeft(2, '0')).join();
  }

  return Corners(at(false, false), at(true, false), at(true, true), at(false, true));
}
