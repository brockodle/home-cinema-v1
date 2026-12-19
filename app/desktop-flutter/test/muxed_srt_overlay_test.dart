import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/muxed_srt_overlay.dart';
import 'package:homecinema_desktop/playback/player_vlc_pane.dart';
import 'package:homecinema_desktop/playback/srt_cues.dart';

void main() {
  testWidgets('loading label then cue text without blanking on engine gap',
      (tester) async {
    final tick = ValueNotifier<VlcPlaybackTick?>(null);
    const cues = <SrtCue>[
      SrtCue(
        start: Duration(seconds: 1),
        end: Duration(seconds: 5),
        text: 'Hello there',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MuxedSrtOverlay(
            cues: const [],
            loading: true,
            loadingLabel: 'Loading subtitles…',
            timelinePosition: (p) => p,
            vlcTick: tick,
          ),
        ),
      ),
    );
    expect(find.text('Loading subtitles…'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MuxedSrtOverlay(
            cues: cues,
            loading: false,
            timelinePosition: (p) => p,
            vlcTick: tick,
          ),
        ),
      ),
    );
    // Engine still null — keep prior loading text (no blank flash).
    expect(find.text('Loading subtitles…'), findsOneWidget);

    tick.value = const VlcPlaybackTick(
      position: Duration(seconds: 2),
      duration: Duration(minutes: 10),
      isPlaying: true,
      bufferingProgress: 1,
    );
    await tester.pump();
    expect(find.text('Hello there'), findsOneWidget);
    expect(find.text('Loading subtitles…'), findsNothing);

    tick.dispose();
  });
}
