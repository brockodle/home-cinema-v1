import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/vlc_audio_track.dart';
import 'package:homecinema_desktop/widgets/playback_options_panel.dart';

void main() {
  test('mediaStreamCodecPrefersPassthrough detects lossless / DTS / EAC3', () {
    expect(mediaStreamCodecPrefersPassthrough('truehd'), isTrue);
    expect(mediaStreamCodecPrefersPassthrough('dts'), isTrue);
    expect(mediaStreamCodecPrefersPassthrough('ac3'), isFalse);
  });

  test('pickDefaultDecodedAudioFfprobeIndex skips passthrough codecs', () {
    const snap = MediaStreamsSnapshot(
      audio: [
        MediaStreamEntry(index: 1, codec: 'truehd', defaultTrack: true),
        MediaStreamEntry(index: 2, codec: 'ac3'),
      ],
    );
    expect(pickDefaultDecodedAudioFfprobeIndex(snap), 2);
  });

  test('vlcAudioOrdinalFromFfprobeIndex maps absolute stream index', () {
    const audio = [
      MediaStreamEntry(index: 1, codec: 'truehd'),
      MediaStreamEntry(index: 2, codec: 'ac3'),
    ];
    expect(vlcAudioOrdinalFromFfprobeIndex(2, audio), 1);
    expect(vlcAudioOrdinalFromFfprobeIndex(99, audio), isNull);
  });

  test('vlcLibvlcAudioSetTrackIdFromOrdinal never passes 0 (mute)', () {
    expect(vlcLibvlcAudioSetTrackIdFromOrdinal(null), isNull);
    expect(vlcLibvlcAudioSetTrackIdFromOrdinal(-1), isNull);
    expect(vlcLibvlcAudioSetTrackIdFromOrdinal(0), 1);
    expect(vlcLibvlcAudioSetTrackIdFromOrdinal(1), 2);
  });

  test('vlcForcePcmDecodeArgv is avcodec only (music, not video)', () {
    expect(vlcForcePcmDecodeArgv, ['--codec=avcodec']);
  });
}
