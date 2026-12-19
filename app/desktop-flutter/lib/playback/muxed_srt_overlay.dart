import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'player_vlc_pane.dart';
import 'srt_cues.dart';
import 'subtitle_markup.dart';

/// Flutter SRT captions over libVLC / media_kit.
///
/// Rebuilds **only when cue text changes** (not every playhead tick). Re-parsing
/// HTML + IntrinsicWidth on a 250ms tick was hitching the dart_vlc texture path.
class MuxedSrtOverlay extends StatefulWidget {
  const MuxedSrtOverlay({
    super.key,
    required this.cues,
    required this.timelinePosition,
    this.vlcTick,
    this.mpvPositionStream,
    this.mpvPositionNow,
    this.fontSize = 24,
    this.loading = false,
    this.loadingLabel = 'Loading subtitles…',
  });

  final List<SrtCue> cues;
  final Duration Function(Duration enginePosition) timelinePosition;
  final ValueListenable<VlcPlaybackTick?>? vlcTick;
  final Stream<Duration>? mpvPositionStream;
  final Duration Function()? mpvPositionNow;
  final double fontSize;
  final bool loading;
  final String loadingLabel;

  @override
  State<MuxedSrtOverlay> createState() => _MuxedSrtOverlayState();
}

class _MuxedSrtOverlayState extends State<MuxedSrtOverlay> {
  String? _text;
  List<InlineSpan>? _spans;
  TextStyle? _spanStyle;
  VoidCallback? _vlcListener;
  StreamSubscription<Duration>? _mpvSub;

  @override
  void initState() {
    super.initState();
    _attach();
    _syncFromEngine(notify: false);
  }

  @override
  void didUpdateWidget(covariant MuxedSrtOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.vlcTick != widget.vlcTick ||
        oldWidget.mpvPositionStream != widget.mpvPositionStream) {
      _detach();
      _attach();
    }
    if (!identical(oldWidget.cues, widget.cues) ||
        oldWidget.loading != widget.loading ||
        oldWidget.fontSize != widget.fontSize) {
      _spans = null;
      _spanStyle = null;
      _syncFromEngine(notify: true);
    }
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  void _attach() {
    final tick = widget.vlcTick;
    if (tick != null) {
      _vlcListener = () => _syncFromEngine(notify: true);
      tick.addListener(_vlcListener!);
    }
    final stream = widget.mpvPositionStream;
    if (stream != null) {
      _mpvSub = stream.listen((_) => _syncFromEngine(notify: true));
    }
  }

  void _detach() {
    final tick = widget.vlcTick;
    final listener = _vlcListener;
    if (tick != null && listener != null) {
      tick.removeListener(listener);
    }
    _vlcListener = null;
    _mpvSub?.cancel();
    _mpvSub = null;
  }

  Duration? _enginePosition() {
    final tick = widget.vlcTick?.value;
    if (tick != null) return tick.position;
    final now = widget.mpvPositionNow;
    if (now != null) return now();
    return null;
  }

  void _syncFromEngine({required bool notify}) {
    if (widget.loading) {
      _commitText(widget.loadingLabel, notify: notify);
      return;
    }
    if (widget.cues.isEmpty) {
      _commitText(null, notify: notify);
      return;
    }
    final engine = _enginePosition();
    if (engine == null) {
      // Keep prior cue/loading text across brief engine gaps (VLC reopen /
      // tick coalesce) so loading→showing does not flash blank.
      return;
    }
    final pos = widget.timelinePosition(engine);
    _commitText(cueTextAt(widget.cues, pos), notify: notify);
  }

  void _commitText(String? next, {required bool notify}) {
    if (next == _text) return;
    _text = next;
    _spans = null;
    _spanStyle = null;
    if (notify && mounted) setState(() {});
  }

  List<InlineSpan> _spansFor(String text, TextStyle base) {
    if (_spans != null && identical(_spanStyle, base)) return _spans!;
    _spanStyle = base;
    _spans = subtitleSrtBlockToSpans(text, base);
    return _spans!;
  }

  @override
  Widget build(BuildContext context) {
    final text = _text;
    if (text == null || text.isEmpty) return const SizedBox.shrink();

    final fontSize = MediaQuery.textScalerOf(context).scale(widget.fontSize);
    final base = TextStyle(
      color: Colors.white,
      fontSize: fontSize,
      height: 1.35,
      fontWeight: FontWeight.w500,
      shadows: const [
        Shadow(
          offset: Offset(0, 1),
          blurRadius: 8,
          color: Colors.black87,
        ),
      ],
    );
    final maxW = MediaQuery.sizeOf(context).width * 0.92;

    return RepaintBoundary(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxW),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.60),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text.rich(
                TextSpan(children: _spansFor(text, base)),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
