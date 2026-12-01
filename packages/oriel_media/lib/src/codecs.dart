// Codecs the box plays, by FFmpeg name, for the device profiles sent to
// servers. Kodi decodes the audio and subtitle formats itself; video needs a
// hardware decoder.

/// Video codecs the box may decode in hardware. The box reports which it
/// has; files in other codecs need a conversion.
const hardwareCodecs = ['h264', 'hevc', 'av1', 'vp9', 'mpeg1video', 'mpeg2video', 'mpeg4', 'vc1'];
const audioCodecs = ['aac', 'ac3', 'eac3', 'dca', 'truehd', 'flac', 'opus', 'mp3', 'mp2', 'pcm'];
const subtitleCodecs = ['srt', 'ass', 'ssa', 'pgs', 'vobsub', 'dvd_subtitle', 'mov_text', 'webvtt'];
