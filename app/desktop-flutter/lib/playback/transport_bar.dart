import 'package:flutter/material.dart';

import 'playback_chapter.dart';

/// Desktop-style transport: play/pause, time labels, optional scrub slider, buffer hint.
class TransportBar extends StatefulWidget {
  const TransportBar({
    super.key,
    required this.position,
    required this.duration,
    this.bufferEnd,
    /// When set (0–1), used instead of computing from [bufferEnd] (e.g. libVLC).
    this.bufferFraction,
    required this.playing,
    required this.onPlayPause,
    this.onSeek,
    this.onSkipNext,
    this.skipNextEnabled = false,
    this.scrubEnabled = true,
    this.volume = 100.0,
    this.onVolume,
    this.remuxHint = false,
    this.transportLabel,
    /// Soft Stack MKV chapters — scrub pips with hover titles.
    this.chapters = const [],
    /// Dark semi-transparent bar for theater overlay; no solid [Material] panel.
    this.theaterOverlay = false,
  });

  final Duration position;
  final Duration duration;
  final Duration? bufferEnd;
  final double? bufferFraction;
  final bool playing;
  final VoidCallback onPlayPause;
  final void Function(Duration target)? onSeek;
  final VoidCallback? onSkipNext;
  final bool skipNextEnabled;
  final bool scrubEnabled;
  final double volume;
  final ValueChanged<double>? onVolume;
  final bool remuxHint;
  final String? transportLabel;
  final List<PlaybackChapter> chapters;
  final bool theaterOverlay;

  static String fmt(Duration d) {
    if (d.inMilliseconds <= 0) return '00:00';
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:'
          '${m.toString().padLeft(2, '0')}:'
          '${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:'
        '${s.toString().padLeft(2, '0')}';
  }

  @override
  State<TransportBar> createState() => _TransportBarState();
}

class _TransportBarState extends State<TransportBar> {
  double? _scrubLocalMs;
  double? _volumeLocal;

  @override
  void didUpdateWidget(covariant TransportBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_scrubLocalMs != null &&
        oldWidget.position != widget.position &&
        oldWidget.duration == widget.duration) {
      /* keep local scrub until drag ends */
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onVideo = widget.theaterOverlay;
    final hasDuration = widget.duration.inMilliseconds > 0;
    final maxMs = hasDuration
        ? widget.duration.inMilliseconds.toDouble()
        : 1.0;
    final livePos = widget.position.inMilliseconds
        .clamp(0, maxMs.round())
        .toDouble();
    final posMs = _scrubLocalMs ?? livePos;
    double? bufferFrac = widget.bufferFraction;
    if (bufferFrac == null &&
        hasDuration &&
        widget.bufferEnd != null &&
        widget.bufferEnd!.inMilliseconds > 0) {
      bufferFrac =
          (widget.bufferEnd!.inMilliseconds / widget.duration.inMilliseconds)
              .clamp(0.0, 1.0);
    }

    final timeStyle = TextStyle(
      fontFeatures: const [FontFeature.tabularFigures()],
      fontSize: 13,
      color: onVideo ? Colors.white : null,
      shadows: onVideo
          ? const [
              Shadow(offset: Offset(0, 1), blurRadius: 4, color: Colors.black87),
            ]
          : null,
    );
    final iconTheme = onVideo ? Colors.white : null;

    final dense = onVideo;
    final iconConstraints = dense
        ? const BoxConstraints(minWidth: 36, minHeight: 36)
        : const BoxConstraints(minWidth: 48, minHeight: 48);
    final inner = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: dense ? 4 : 12,
        vertical: dense ? 0 : 8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.remuxHint && !dense)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                'Server remux: each scrub restarts the encode briefly; resume uses your saved position.',
                style: TextStyle(
                  fontSize: 11,
                  color: onVideo
                      ? Colors.white70
                      : theme.colorScheme.tertiary,
                ),
              ),
            ),
          if (widget.transportLabel != null &&
              widget.transportLabel!.trim().isNotEmpty &&
              !dense)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(
                    widget.transportLabel!,
                    style: TextStyle(
                      fontSize: 11,
                      color: onVideo ? Colors.white : null,
                    ),
                  ),
                ),
              ),
            ),
          Row(
            children: [
              IconButton(
                tooltip: widget.playing ? 'Pause' : 'Play',
                onPressed: widget.onPlayPause,
                color: iconTheme,
                visualDensity:
                    dense ? VisualDensity.compact : VisualDensity.standard,
                constraints: iconConstraints,
                padding: dense ? EdgeInsets.zero : null,
                icon: Icon(widget.playing ? Icons.pause : Icons.play_arrow),
              ),
              if (widget.onSkipNext != null)
                IconButton(
                  tooltip: 'Next episode',
                  onPressed: widget.skipNextEnabled ? widget.onSkipNext : null,
                  color: iconTheme,
                  visualDensity:
                      dense ? VisualDensity.compact : VisualDensity.standard,
                  constraints: iconConstraints,
                  padding: dense ? EdgeInsets.zero : null,
                  icon: const Icon(Icons.skip_next),
                ),
              Text(
                TransportBar.fmt(
                  Duration(milliseconds: posMs.round()),
                ),
                style: timeStyle,
              ),
              Text(
                ' / ',
                style: timeStyle.copyWith(fontFeatures: null),
              ),
              Text(
                hasDuration
                    ? TransportBar.fmt(widget.duration)
                    : '--:--',
                style: timeStyle.copyWith(
                  color: onVideo
                      ? Colors.white70
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (widget.onVolume != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(width: 8),
                    Icon(
                      (_volumeLocal ?? widget.volume) <= 0.01
                          ? Icons.volume_off
                          : Icons.volume_up,
                      size: 20,
                      color: onVideo
                          ? Colors.white70
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    SizedBox(
                      width: 120,
                      child: SliderTheme(
                        data: onVideo
                            ? SliderTheme.of(context).copyWith(
                                trackHeight: 3,
                                activeTrackColor: Colors.white70,
                                inactiveTrackColor: Colors.white24,
                                thumbColor: Colors.white,
                                overlayColor: Colors.white24,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 5,
                                ),
                              )
                            : SliderTheme.of(context),
                        child: Slider(
                          value: (_volumeLocal ?? widget.volume).clamp(0.0, 100.0),
                          max: 100,
                          onChangeStart: (v) {
                            setState(() => _volumeLocal = v);
                          },
                          onChanged: (v) {
                            setState(() => _volumeLocal = v);
                            widget.onVolume?.call(v);
                          },
                          onChangeEnd: (v) {
                            widget.onVolume?.call(v);
                            setState(() => _volumeLocal = null);
                          },
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
            if (hasDuration &&
                widget.scrubEnabled &&
                widget.onSeek != null)
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: dense ? 3 : 4,
                  thumbShape: RoundSliderThumbShape(
                    enabledThumbRadius: dense ? 5 : 6,
                  ),
                  overlayShape: RoundSliderOverlayShape(
                    overlayRadius: dense ? 10 : 16,
                  ),
                ),
                child: SizedBox(
                  height: dense ? 22 : 28,
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    clipBehavior: Clip.none,
                    children: [
                      if (bufferFrac != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: LinearProgressIndicator(
                            value: bufferFrac,
                            minHeight: dense ? 3 : 4,
                            borderRadius: BorderRadius.circular(2),
                            backgroundColor:
                                theme.colorScheme.surfaceContainerHigh,
                          ),
                        ),
                      Slider(
                        value: posMs.clamp(0.0, maxMs),
                        max: maxMs,
                        onChangeStart: (_) {
                          setState(() => _scrubLocalMs = livePos);
                        },
                        onChanged: (v) {
                          setState(() => _scrubLocalMs = v);
                        },
                        onChangeEnd: (v) {
                          widget.onSeek!(Duration(milliseconds: v.round()));
                          setState(() => _scrubLocalMs = null);
                        },
                      ),
                      // Pips above the slider so hover/tap works; narrow hit targets.
                      if (widget.chapters.isNotEmpty)
                        Positioned.fill(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: _ChapterPipsOverlay(
                              chapters: widget.chapters,
                              durationMs: maxMs,
                              onVideo: onVideo,
                              accent: theme.colorScheme.primary,
                              onSeek: (ch) {
                                widget.onSeek!(ch.start);
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              )
            else if (!hasDuration)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: LinearProgressIndicator(
                  minHeight: 3,
                  color: onVideo ? Colors.orange : null,
                  backgroundColor:
                      onVideo ? Colors.white24 : null,
                ),
              ),
        ],
      ),
    );

    if (onVideo) {
      // The player screen renders a dedicated vignette layer behind chrome.
      // Keep the bar itself transparent so we don't double-darken or misalign fades.
      return inner;
    }
    return Material(
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.95),
      child: inner,
    );
  }
}

class _ChapterPipsOverlay extends StatefulWidget {
  const _ChapterPipsOverlay({
    required this.chapters,
    required this.durationMs,
    required this.onVideo,
    required this.accent,
    required this.onSeek,
  });

  final List<PlaybackChapter> chapters;
  final double durationMs;
  final bool onVideo;
  final Color accent;
  final ValueChanged<PlaybackChapter> onSeek;

  @override
  State<_ChapterPipsOverlay> createState() => _ChapterPipsOverlayState();
}

class _ChapterPipsOverlayState extends State<_ChapterPipsOverlay> {
  int? _hoverIndex;

  @override
  Widget build(BuildContext context) {
    if (widget.durationMs <= 0) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        if (w <= 0) return const SizedBox.shrink();
        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (var i = 0; i < widget.chapters.length; i++)
              _buildPip(context, i, w),
          ],
        );
      },
    );
  }

  Widget _buildPip(BuildContext context, int i, double trackW) {
    final ch = widget.chapters[i];
    final frac = (ch.startSec * 1000.0 / widget.durationMs).clamp(0.0, 1.0);
    final left = frac * trackW;
    final hot = _hoverIndex == i;
    final label = ch.displayTitle(index1Based: i + 1);
    final time = TransportBar.fmt(ch.start);
    final tip = '$label · $time';
    final pipColor = hot
        ? widget.accent
        : (widget.onVideo ? Colors.white : Colors.white70);
    return Positioned(
      left: left - 5,
      top: 0,
      bottom: 0,
      width: 10,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hoverIndex = i),
        onExit: (_) {
          if (_hoverIndex == i) setState(() => _hoverIndex = null);
        },
        child: Tooltip(
          message: tip,
          waitDuration: const Duration(milliseconds: 200),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => widget.onSeek(ch),
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: hot ? 4 : 2,
                height: hot ? 14 : 10,
                decoration: BoxDecoration(
                  color: pipColor,
                  borderRadius: BorderRadius.circular(2),
                  boxShadow: hot
                      ? [
                          BoxShadow(
                            color: widget.accent.withValues(alpha: 0.55),
                            blurRadius: 6,
                          ),
                        ]
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
