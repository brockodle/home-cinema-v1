import '../widgets/playback_options_panel.dart';

/// Codecs that often trigger S/PDIF / HDMI passthrough on Pulse iec958 sinks.
bool mediaStreamCodecPrefersPassthrough(String? codec) {
  final c = (codec ?? '').toLowerCase().trim();
  if (c.isEmpty) return false;
  if (c.contains('truehd') || c.contains('mlp') || c.contains('atmos')) {
    return true;
  }
  if (c.contains('eac3') || c.contains('e-ac-3')) return true;
  if (c.contains('dts') || c == 'dca' || c.contains('dca')) return true;
  return false;
}

/// ffprobe absolute stream index for the first audio track that decodes to PCM reliably.
int? pickDefaultDecodedAudioFfprobeIndex(MediaStreamsSnapshot snap) {
  if (snap.audio.isEmpty) return null;
  for (final a in snap.audio) {
    if (!mediaStreamCodecPrefersPassthrough(a.codec)) return a.index;
  }
  return snap.audio.first.index;
}

/// Prefer libavcodec so surround tracks decode to PCM (Pulse-safe).
///
/// **Music-only.** Never add this to the video player — `--codec=avcodec` forces
/// software H.264/HEVC (`av:h264:df*` threads) and tanks framerate; `--avcodec-hw`
/// does not reliably recover HW decode once avcodec is preferred for video.
const List<String> vlcForcePcmDecodeArgv = ['--codec=avcodec'];

/// `libvlc_audio_set_track(0)` disables audio. Never pass a 0-based ordinal through.
int? vlcLibvlcAudioSetTrackIdFromOrdinal(int? ordinal) {
  if (ordinal == null || ordinal < 0) return null;
  return ordinal + 1;
}

/// ffprobe absolute stream index → 0-based audio ordinal (UI lists).
int? vlcAudioOrdinalFromFfprobeIndex(
  int ffprobeIndex,
  List<MediaStreamEntry> audioTracks,
) {
  final ordinal = audioTracks.indexWhere((a) => a.index == ffprobeIndex);
  if (ordinal < 0) return null;
  return ordinal;
}
