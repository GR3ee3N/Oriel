// Silo sends a ThumbHash (https://evanw.github.io/thumbhash/) beside each
// image: a few bytes holding a blurred version of it. Cupola draws that blur
// in place of an episode still that would spoil the episode, as Silo has no
// blurred images of its own, and takes the backdrop's corner colours from it.
//
// A hash is a header of averages and scales, then cosine coefficients for a
// lightness channel (L), two colour channels (P, Q) and, optionally, alpha,
// packed four bits each.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:oriel_media/oriel_media.dart';

typedef Decoded = ({int w, int h, Uint8List rgba});

Uint8List? _bytes(String hash) {
  try {
    return base64.decode(base64.normalize(hash.replaceAll('-', '+').replaceAll('_', '/')));
  } on FormatException {
    return null;
  }
}

int _clamp(double v) => v.isNaN ? 0 : v.round().clamp(0, 255);

/// Decode a hash into an image at most 32 pixels on its longest side.
Decoded? decode(String hash) {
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
  final aAc = alpha ? channel(5, 5, aScale) : <double>[];

  // The shape comes from the counts as stored, before the minimum of 3.
  final stored = header16 & 7;
  if (stored == 0) return null;
  final ratio = landscape ? (alpha ? 5 : 7) / stored : stored / (alpha ? 5 : 7);
  final w = (ratio > 1 ? 32 : 32 * ratio).round();
  final h = (ratio > 1 ? 32 / ratio : 32).round();
  if (w == 0 || h == 0) return null;
  final rgba = Uint8List(w * h * 4);
  final fx = List<double>.filled(7, 0), fy = List<double>.filled(7, 0);
  for (var y = 0, i = 0; y < h; y++) {
    for (var x = 0; x < w; x++, i += 4) {
      var l = lDc, p = pDc, q = qDc, a = aDc;
      for (var cx = 0, m = math.max(lx, alpha ? 5 : 3); cx < m; cx++) {
        fx[cx] = math.cos(math.pi / w * (x + 0.5) * cx);
      }
      for (var cy = 0, m = math.max(ly, alpha ? 5 : 3); cy < m; cy++) {
        fy[cy] = math.cos(math.pi / h * (y + 0.5) * cy);
      }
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
      // L, P and Q to RGB.
      final blue = l - 2 / 3 * p;
      final red = (3 * l - blue + q) / 2;
      final green = red - q;
      rgba[i] = _clamp(255 * red);
      rgba[i + 1] = _clamp(255 * green);
      rgba[i + 2] = _clamp(255 * blue);
      rgba[i + 3] = _clamp(255 * a);
    }
  }
  return (w: w, h: h, rgba: rgba);
}

String _hex(int v) => v.toRadixString(16).padLeft(2, '0');

/// The decoded image's four corner colours.
Corners? corners(String? hash) {
  final d = hash == null ? null : decode(hash);
  if (d == null) return null;
  String at(int x, int y) {
    final i = (y * d.w + x) * 4;
    return _hex(d.rgba[i]) + _hex(d.rgba[i + 1]) + _hex(d.rgba[i + 2]);
  }

  return Corners(at(0, 0), at(d.w - 1, 0), at(d.w - 1, d.h - 1), at(0, d.h - 1));
}

/// A transparent pixel, for a hash that can't be read.
const _empty = 'data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7';
final _drawn = <String, String>{};

/// A PNG data URL of the blurred image, which the interface scales up.
String blurred(String? hash) {
  final key = hash ?? '';
  final known = _drawn[key];
  if (known != null) return known;
  final d = hash == null ? null : decode(hash);
  final url = d == null ? _empty : 'data:image/png;base64,${base64.encode(_png(d))}';
  if (_drawn.length > 500) _drawn.clear();
  return _drawn[key] = url;
}

final _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = c & 1 != 0 ? 0xedb88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int _crc(List<int> bytes) {
  var c = 0xffffffff;
  for (final b in bytes) {
    c = _crcTable[(c ^ b) & 0xff] ^ (c >> 8);
  }
  return c ^ 0xffffffff;
}

/// An RGBA PNG of [d].
Uint8List _png(Decoded d) {
  final out = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  void chunk(String type, List<int> data) {
    final body = [...ascii.encode(type), ...data];
    out
      ..add((ByteData(4)..setUint32(0, data.length)).buffer.asUint8List())
      ..add(body)
      ..add((ByteData(4)..setUint32(0, _crc(body))).buffer.asUint8List());
  }

  final header = ByteData(13)
    ..setUint32(0, d.w)
    ..setUint32(4, d.h)
    ..setUint8(8, 8)
    ..setUint8(9, 6);
  chunk('IHDR', header.buffer.asUint8List());
  // Each row starts with filter type 0, none.
  final rows = BytesBuilder();
  for (var y = 0; y < d.h; y++) {
    rows
      ..addByte(0)
      ..add(Uint8List.sublistView(d.rgba, y * d.w * 4, (y + 1) * d.w * 4));
  }
  chunk('IDAT', ZLibEncoder().convert(rows.takeBytes()));
  chunk('IEND', const []);
  return out.takeBytes();
}
