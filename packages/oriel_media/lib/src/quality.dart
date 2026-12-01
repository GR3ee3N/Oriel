/// Original playback or a transcode bitrate limit in kbps. Every server uses these steps.
class Quality {
  const Quality(this.kbps, this.label, this.resolution);
  final int kbps;
  final String label;

  /// Maximum transcode resolution.
  final String resolution;
}

const original = 0;

const qualities = [
  Quality(original, 'Original', ''),
  Quality(20000, '20 Mbps, 1080p', '1920x1080'),
  Quality(12000, '12 Mbps, 1080p', '1920x1080'),
  Quality(8000, '8 Mbps, 1080p', '1920x1080'),
  Quality(4000, '4 Mbps, 720p', '1280x720'),
  Quality(2000, '2 Mbps, 720p', '1280x720'),
  Quality(1500, '1.5 Mbps, 480p', '720x480'),
  Quality(720, '720 kbps, 360p', '640x360'),
];

Quality qualityOf(int kbps) => qualities.firstWhere((q) => q.kbps == kbps, orElse: () => qualities.first);
