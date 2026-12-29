// Scrub previews in Roku's BIF (base index frames) format. One file holds a
// version's JPEGs at timestamped intervals:
//
//   0   magic 89 42 49 46 0d 0a 1a 0a
//   8   version, u32 LE
//   12  number of frames, u32 LE
//   16  timestamp multiplier in ms, u32 LE (0 means 1000)
//   64  index: (timestamp u32, offset u32) per frame, then a terminator
//       whose offset is the end of the last frame

import 'dart:typed_data';

import 'provider.dart';

class Bif implements Thumbs {
  Bif._(this._data, this._index, this._count, this._interval);
  final Uint8List _data;
  final ByteData _index;
  final int _count, _interval;
  int _lastIndex = -1;
  BytesFrame? _lastFrame;

  /// The previews in [data]; null when it holds none.
  static Bif? parse(Uint8List? data) {
    if (data == null || data.length < 64) return null;
    final view = ByteData.sublistView(data);
    if (view.getUint32(0) != 0x89424946) return null;
    final count = view.getUint32(12, Endian.little);
    final interval = view.getUint32(16, Endian.little);
    final indexEnd = 64 + (count + 1) * 8;
    if (count == 0 || indexEnd > data.length) return null;
    return Bif._(data, ByteData.sublistView(data, 64, indexEnd), count, interval == 0 ? 1000 : interval);
  }

  @override
  Frame? frameAt(double seconds) {
    if (!seconds.isFinite) return null;
    final s = seconds < 0 ? 0.0 : seconds;
    final t = s * 1000 / _interval;
    var lo = 0, hi = _count - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_index.getUint32(mid * 8, Endian.little) <= t) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    if (lo == _lastIndex && _lastFrame != null) return _lastFrame;
    final start = _index.getUint32(lo * 8 + 4, Endian.little);
    final end = _index.getUint32((lo + 1) * 8 + 4, Endian.little);
    if (start < 64 + _index.lengthInBytes || end <= start || end > _data.length) return null;
    // The image cache can keep this JPEG after playback releases the BIF file.
    _lastIndex = lo;
    return _lastFrame = BytesFrame(_data.sublist(start, end));
  }
}
