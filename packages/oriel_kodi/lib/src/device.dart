// Hardware video codecs reported by Amlogic's vcodec_profile, for direct-play
// and transcode decisions. Unsupported codecs appear as `<codec>_unsupport`,
// such as AV1 on S922X.

import 'dart:io';

import 'log.dart';

const _profile = '/sys/class/amstream/vcodec_profile';

// Map Amlogic driver names to FFmpeg codec names.
const _codecs = {
  'h264': 'h264',
  'mh264': 'h264',
  'hevc': 'hevc',
  'hevc_fb': 'hevc',
  'vp9': 'vp9',
  'vp9_fb': 'vp9',
  'av1': 'av1',
  'av1_fb': 'av1',
  'amvdec_av1': 'av1',
  'mpeg12': 'mpeg2video',
  'mmpeg12': 'mpeg2video',
  'mpeg4': 'mpeg4',
  'mmpeg4': 'mpeg4',
  'vc1': 'vc1',
};

bool _read = false;
List<String>? _decoders;

/// Parse Amlogic vcodec_profile lines into sorted FFmpeg codec names, or null
/// when no known decoder is recognized.
List<String>? parseHardwareDecoders(Iterable<String> lines) {
  final found = <String>{};
  for (final line in lines) {
    final colon = line.indexOf(':');
    if (colon < 0) continue;
    final mapped = _codecs[line.substring(0, colon).trim()];
    if (mapped != null) found.add(mapped);
  }
  if (found.isEmpty) return null;
  if (found.contains('mpeg2video')) found.add('mpeg1video');
  return found.toList()..sort();
}

/// Hardware video codecs in FFmpeg notation, or null if the driver profile
/// cannot be read or lists no recognized decoders. Read once per run.
List<String>? hardwareDecoders() {
  if (_read) return _decoders;
  _read = true;
  try {
    _decoders = parseHardwareDecoders(File(_profile).readAsLinesSync());
    log(_decoders != null ? 'hardware decoders: ${_decoders!.join(' ')}' : 'hardware decoders: none recognized');
  } on FileSystemException catch (e) {
    _decoders = null;
    log('hardware decoders: unavailable (${e.message})');
  }
  return _decoders;
}
