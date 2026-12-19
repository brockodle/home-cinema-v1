import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/playback_options_panel.dart';
import 'playback_transport.dart';
import 'transport_bar.dart';

/// Soft Stack “nerd statistics” sheet — stream / path / size facts.
class PlayerNerdStatsOverlay extends StatelessWidget {
  const PlayerNerdStatsOverlay({
    super.key,
    required this.onClose,
    this.videoCodec,
    this.audioSummary,
    this.subtitleSummary,
    this.width,
    this.height,
    this.bitRate,
    this.fileSizeBytes,
    this.duration,
    this.formatName,
    this.transportLabel,
    this.relativePath,
    this.nasAbsolutePath,
    this.onOpenFolder,
    this.openFolderEnabled = false,
    this.openFolderHint,
  });

  final VoidCallback onClose;
  final String? videoCodec;
  final String? audioSummary;
  final String? subtitleSummary;
  final int? width;
  final int? height;
  final int? bitRate;
  final int? fileSizeBytes;
  final Duration? duration;
  final String? formatName;
  final String? transportLabel;
  final String? relativePath;
  final String? nasAbsolutePath;
  final VoidCallback? onOpenFolder;
  final bool openFolderEnabled;
  final String? openFolderHint;

  static String formatBitRate(int? bps) {
    if (bps == null || bps <= 0) return '—';
    if (bps >= 1e6) return '${(bps / 1e6).toStringAsFixed(2)} Mbps';
    if (bps >= 1e3) return '${(bps / 1e3).toStringAsFixed(0)} kbps';
    return '$bps bps';
  }

  static String formatFileSize(int? bytes) {
    if (bytes == null || bytes <= 0) return '—';
    const kb = 1024.0;
    const mb = kb * 1024;
    const gb = mb * 1024;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
    if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
    if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  static String formatResolution(int? w, int? h) {
    if (w == null || h == null || w <= 0 || h <= 0) return '—';
    return '$w×$h';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rows = <(String, String)>[
      ('Container', (formatName ?? '').trim().isEmpty ? '—' : formatName!.trim()),
      ('Video', (videoCodec ?? '').trim().isEmpty ? '—' : videoCodec!.trim()),
      ('Resolution', formatResolution(width, height)),
      ('Bitrate', formatBitRate(bitRate)),
      ('File size', formatFileSize(fileSizeBytes)),
      (
        'Duration',
        duration != null && duration!.inMilliseconds > 0
            ? TransportBar.fmt(duration!)
            : '—',
      ),
      ('Audio', (audioSummary ?? '').trim().isEmpty ? '—' : audioSummary!.trim()),
      (
        'Subtitles',
        (subtitleSummary ?? '').trim().isEmpty ? '—' : subtitleSummary!.trim(),
      ),
      (
        'Transport',
        (transportLabel ?? '').trim().isEmpty ? '—' : transportLabel!.trim(),
      ),
    ];

    return Material(
      color: Colors.black.withValues(alpha: 0.72),
      child: SafeArea(
        child: Align(
          alignment: Alignment.topRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 56, 16, 16),
              child: Material(
                elevation: 8,
                color: cs.surfaceContainerHigh.withValues(alpha: 0.96),
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.info_outline, color: cs.primary, size: 22),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Stream info',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            onPressed: onClose,
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      for (final row in rows)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 92,
                                child: Text(
                                  row.$1,
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelMedium
                                      ?.copyWith(
                                        color: cs.onSurfaceVariant,
                                      ),
                                ),
                              ),
                              Expanded(
                                child: SelectableText(
                                  row.$2,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if ((relativePath ?? '').trim().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Path',
                          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                        ),
                        SelectableText(
                          relativePath!.trim(),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      if ((nasAbsolutePath ?? '').trim().isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          'NAS path',
                          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                        ),
                        SelectableText(
                          nasAbsolutePath!.trim(),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: openFolderEnabled ? onOpenFolder : null,
                          icon: const Icon(Icons.folder_open, size: 18),
                          label: const Text('Open folder'),
                        ),
                      ),
                      if (!openFolderEnabled &&
                          (openFolderHint ?? '').trim().isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            openFolderHint!.trim(),
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ),
                      if ((nasAbsolutePath ?? '').trim().isNotEmpty)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: nasAbsolutePath!.trim()),
                              );
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('NAS path copied'),
                                    duration: Duration(seconds: 2),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.copy, size: 18),
                            label: const Text('Copy NAS path'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Build a short transport label from a play URL.
String nerdStatsTransportLabel(String? playUrl) {
  if (playUrl == null || playUrl.isEmpty) return '—';
  final t = playbackTransportFromUrl(playUrl);
  return switch (t) {
    PlaybackTransportMode.directSftp => 'SFTP / SSH',
    PlaybackTransportMode.httpRange => 'HTTP Range',
    PlaybackTransportMode.remux => 'HTTP remux',
  };
}

/// Summarize media-stream lists for the nerd sheet.
String summarizeMediaStreams(List<MediaStreamEntry> tracks, {String empty = '—'}) {
  if (tracks.isEmpty) return empty;
  return tracks
      .map((e) => e.displayLabel(fallback: 'track ${e.index}'))
      .join(' · ');
}
