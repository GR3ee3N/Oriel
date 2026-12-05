// An image's four corner colours from its BlurHash (https://blurha.sh), for
// the backdrop's gradient. A BlurHash is a grid of cosine components; at a
// corner each one's basis is 1 or -1, so a corner's colour is their signed sum.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:oriel_media/oriel_media.dart';

const _digits = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#\$%*+,-.:;=?@[]^_{|}~';

final Int8List _table = () {
  final t = Int8List(128)..fillRange(0, 128, -1);
  for (var i = 0; i < _digits.length; i++) {
    t[_digits.codeUnitAt(i)] = i;
  }
  return t;
}();

int _base83(String s, int start, int end) {
  var v = 0;
  for (var i = start; i < end; i++) {
    final c = s.codeUnitAt(i);
    final d = c < 128 ? _table[c] : -1;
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

int _pack(double r, double g, double b) => (_srgb(r) << 16) | (_srgb(g) << 8) | _srgb(b);

double _signedSquare(double v) => v.sign * v * v;

Corners? corners(String? hash) {
  if (hash == null || hash.length < 6) return null;
  final size = _base83(hash, 0, 1);
  if (size < 0) return null;
  final nx = size % 9 + 1, ny = size ~/ 9 + 1;
  if (hash.length != 4 + 2 * nx * ny) return null;
  final maxAcRaw = _base83(hash, 1, 2);
  if (maxAcRaw < 0) return null;
  final maxAc = (maxAcRaw + 1) / 166;
  final dc = _base83(hash, 2, 6);
  if (dc < 0) return null;

  final r0 = _linear(dc >> 16);
  final g0 = _linear((dc >> 8) & 255);
  final b0 = _linear(dc & 255);
  var tlR = r0, tlG = g0, tlB = b0;
  var trR = r0, trG = g0, trB = b0;
  var brR = r0, brG = g0, brB = b0;
  var blR = r0, blG = g0, blB = b0;

  final count = nx * ny;
  for (var n = 1; n < count; n++) {
    final v = _base83(hash, 4 + n * 2, 6 + n * 2);
    if (v < 0) return null;
    final r = _signedSquare(((v ~/ 361) - 9) / 9) * maxAc;
    final g = _signedSquare((((v ~/ 19) % 19) - 9) / 9) * maxAc;
    final b = _signedSquare(((v % 19) - 9) / 9) * maxAc;
    final sx = (n % nx).isOdd ? -1.0 : 1.0;
    final sy = (n ~/ nx).isOdd ? -1.0 : 1.0;
    final sxy = sx * sy;
    tlR += r;
    tlG += g;
    tlB += b;
    trR += r * sx;
    trG += g * sx;
    trB += b * sx;
    brR += r * sxy;
    brG += g * sxy;
    brB += b * sxy;
    blR += r * sy;
    blG += g * sy;
    blB += b * sy;
  }

  return Corners(_pack(tlR, tlG, tlB), _pack(trR, trG, trB), _pack(brR, brG, brB), _pack(blR, blG, blB));
}
