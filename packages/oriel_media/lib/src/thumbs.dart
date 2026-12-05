// Shared trickplay sprite-sheet scrub previews for backends that serve JPEG
// sheets of frames at fixed intervals (Jellyfin, Silo).

import 'provider.dart';

/// Resolves playback timestamps into [TileFrame] coordinates on sprite sheets.
class TileSheetThumbs implements Thumbs {
  const TileSheetThumbs({
    required this.columns,
    required this.rows,
    required this.width,
    required this.height,
    required this.count,
    required this.intervalMs,
    required this.sheetUrl,
    this.headers,
  });

  final int columns, rows, width, height, count, intervalMs;
  final String? Function(int sheetIndex) sheetUrl;
  final Map<String, String>? headers;

  @override
  Frame? frameAt(double seconds) {
    if (!seconds.isFinite || columns <= 0 || rows <= 0 || width <= 0 || height <= 0 || count <= 0 || intervalMs <= 0) {
      return null;
    }
    final s = seconds < 0 ? 0.0 : seconds;
    final perSheet = columns * rows;
    final i = (s * 1000 / intervalMs).floor().clamp(0, count - 1);
    final url = sheetUrl(i ~/ perSheet);
    if (url == null) return null;
    final place = i % perSheet;
    return TileFrame(
      url: url,
      headers: headers,
      tile: (column: place % columns, row: place ~/ columns, columns: columns, width: width, height: height),
    );
  }
}
