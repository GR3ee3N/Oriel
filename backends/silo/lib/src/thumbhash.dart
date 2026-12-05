// Silo sends a ThumbHash (https://evanw.github.io/thumbhash/) beside each
// image: a few bytes holding a blurred version of it. Cupola draws that blur
// in place of an episode still that would spoil the episode, as Silo has no
// blurred images of its own, and takes the backdrop's corner colours from it.
//
// A hash is a header of averages and scales, then cosine coefficients for a
// lightness channel (L), two colour channels (P, Q) and, optionally, alpha,
// packed four bits each.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:oriel_media/oriel_media.dart';

typedef Decoded = ({int w, int h, Uint8List rgba});

class _Parsed {
  _Parsed({
    required this.w,
    required this.h,
    required this.lx,
    required this.ly,
    required this.alpha,
    required this.lDc,
    required this.pDc,
    required this.qDc,
    required this.aDc,
    required this.lAc,
    required this.pAc,
    required this.qAc,
    required this.aAc,
  });

  final int w, h, lx, ly;
  final bool alpha;
  final double lDc, pDc, qDc, aDc;
  final List<double> lAc, pAc, qAc, aAc;

  int get _maxX => math.max(lx, alpha ? 5 : 3);
  int get _maxY => math.max(ly, alpha ? 5 : 3);

  (int r, int g, int b, int a) _sample(List<double> fx, List<double> fy) {
    var l = lDc, p = pDc, q = qDc, a = aDc;
    for (var cy = 0, j = 0; cy < ly; cy++) {
      final f = fy[cy] * 2;
      for (var cx = cy > 0 ? 0 : 1; cx * ly < lx * (ly - cy); cx++, j++) {
        l += lAc[j] * fx[cx] * f;
      }
    }
    for (var cy = 0, j = 0; cy < 3; cy++) {
      final f = fy[cy] * 2;
      for (var cx = cy > 0 ? 0 : 1; cx < 3 - cy; cx++, j++) {
        p += pAc[j] * fx[cx] * f;
        q += qAc[j] * fx[cx] * f;
      }
    }
    if (alpha) {
      for (var cy = 0, j = 0; cy < 5; cy++) {
        final f = fy[cy] * 2;
        for (var cx = cy > 0 ? 0 : 1; cx < 5 - cy; cx++, j++) {
          a += aAc[j] * fx[cx] * f;
        }
      }
    }
    final blue = l - 2 / 3 * p;
    final red = (3 * l - blue + q) / 2;
    final green = red - q;
    return (_clamp(255 * red), _clamp(255 * green), _clamp(255 * blue), _clamp(255 * a));
  }
}

Uint8List? _bytes(String hash) {
  try {
    return base64.decode(base64.normalize(hash.replaceAll('-', '+').replaceAll('_', '/')));
  } on FormatException {
    return null;
  }
}

int _clamp(double v) => v.isNaN ? 0 : v.round().clamp(0, 255);

_Parsed? _parse(String hash) {
  final b = _bytes(hash);
  if (b == null || b.length < 5) return null;
  int at(int i) => i < b.length ? b[i] : 0;
  final header24 = b[0] | (b[1] << 8) | (b[2] << 16);
  final header16 = b[3] | (b[4] << 8);
  final lDc = (header24 & 63) / 63;
  final pDc = ((header24 >> 6) & 63) / 31.5 - 1;
  final qDc = ((header24 >> 12) & 63) / 31.5 - 1;
  final lScale = ((header24 >> 18) & 31) / 31;
  final alpha = header24 >> 23 == 1;
  final pScale = ((header16 >> 3) & 63) / 63;
  final qScale = ((header16 >> 9) & 63) / 63;
  final landscape = header16 >> 15 == 1;
  final lx = math.max(3, landscape ? (alpha ? 5 : 7) : header16 & 7);
  final ly = math.max(3, landscape ? header16 & 7 : (alpha ? 5 : 7));
  final aDc = alpha ? (at(5) & 15) / 15 : 1.0;
  final aScale = alpha ? (at(5) >> 4) / 15 : 0.0;

  // The coefficients follow the header, low nibble first. Colour is
  // quantised harder, so its coefficients are boosted back by a quarter.
  final start = alpha ? 6 : 5;
  var n = 0;
  List<double> channel(int nx, int ny, double scale) {
    final ac = <double>[];
    for (var cy = 0; cy < ny; cy++) {
      for (var cx = cy > 0 ? 0 : 1; cx * ny < nx * (ny - cy); cx++, n++) {
        final byte = at(start + (n >> 1));
        ac.add((((byte >> ((n & 1) << 2)) & 15) / 7.5 - 1) * scale);
      }
    }
    return ac;
  }

  final lAc = channel(lx, ly, lScale);
  final pAc = channel(3, 3, pScale * 1.25);
  final qAc = channel(3, 3, qScale * 1.25);
  final aAc = alpha ? channel(5, 5, aScale) : const <double>[];

  // The shape comes from the counts as stored, before the minimum of 3.
  final stored = header16 & 7;
  if (stored == 0) return null;
  final ratio = landscape ? (alpha ? 5 : 7) / stored : stored / (alpha ? 5 : 7);
  final w = (ratio > 1 ? 32 : 32 * ratio).round();
  final h = (ratio > 1 ? 32 / ratio : 32).round();
  if (w == 0 || h == 0) return null;
  return _Parsed(w: w, h: h, lx: lx, ly: ly, alpha: alpha, lDc: lDc, pDc: pDc, qDc: qDc, aDc: aDc, lAc: lAc, pAc: pAc, qAc: qAc, aAc: aAc);
}

/// Decode a hash into an image at most 32 pixels on its longest side.
Decoded? decode(String hash) {
  final p = _parse(hash);
  if (p == null) return null;
  final mx = p._maxX, my = p._maxY;
  final fxTable = [
    for (var x = 0; x < p.w; x++) [for (var cx = 0; cx < mx; cx++) math.cos(math.pi / p.w * (x + 0.5) * cx)],
  ];
  final fy = List<double>.filled(my, 0);
  final rgba = Uint8List(p.w * p.h * 4);
  for (var y = 0, i = 0; y < p.h; y++) {
    for (var cy = 0; cy < my; cy++) {
      fy[cy] = math.cos(math.pi / p.h * (y + 0.5) * cy);
    }
    for (var x = 0; x < p.w; x++, i += 4) {
      final (r, g, b, a) = p._sample(fxTable[x], fy);
      rgba[i] = r;
      rgba[i + 1] = g;
      rgba[i + 2] = b;
      rgba[i + 3] = a;
    }
  }
  return (w: p.w, h: p.h, rgba: rgba);
}

/// The decoded image's four corner colours, evaluated at the four corners only.
Corners? corners(String? hash) {
  final p = hash == null ? null : _parse(hash);
  if (p == null) return null;
  final mx = p._maxX, my = p._maxY;
  final fx0 = [for (var cx = 0; cx < mx; cx++) math.cos(math.pi / p.w * 0.5 * cx)];
  final fx1 = [for (var cx = 0; cx < mx; cx++) math.cos(math.pi / p.w * (p.w - 0.5) * cx)];
  final fy0 = [for (var cy = 0; cy < my; cy++) math.cos(math.pi / p.h * 0.5 * cy)];
  final fy1 = [for (var cy = 0; cy < my; cy++) math.cos(math.pi / p.h * (p.h - 0.5) * cy)];
  int rgb(List<double> fx, List<double> fy) {
    final (r, g, b, _) = p._sample(fx, fy);
    return (r << 16) | (g << 8) | b;
  }

  return Corners(rgb(fx0, fy0), rgb(fx1, fy0), rgb(fx1, fy1), rgb(fx0, fy1));
}

/// A lazily decoded blurred image of the hash, or null when absent.
LazyRgbaImage? blurImage(String? hash) {
  if (hash == null || hash.isEmpty) return null;
  return LazyRgbaImage(hash, () {
    final d = decode(hash);
    return d == null ? null : (width: d.w, height: d.h, rgba: d.rgba);
  });
}
