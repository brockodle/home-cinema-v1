import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../theme/app_spacing.dart';
import 'cast_playback.dart';

/// Home tab card: bookmark the NAS-hosted TV receiver and explain Play on TV.
class TvReceiverSetupCard extends StatelessWidget {
  const TvReceiverSetupCard({
    super.key,
    required this.config,
  });

  final Map<String, dynamic>? config;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = config?['enabled'] == true;
    final url = config?['receiverPageUrl'] as String?;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.panelInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.cast, color: scheme.primary),
                const SizedBox(width: 10),
                Text(
                  'Play on TV',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (!enabled)
              Text(
                'Set PUBLIC_APP_URL on the NAS to a LAN IP your TV can reach, '
                'then restart the server.',
                style: TextStyle(color: scheme.onSurfaceVariant),
              )
            else ...[
              Text(
                config?['castSenderAvailable'] == true
                    ? 'Use Play on TV to pick your Chromecast or Google TV. '
                        'The app launches your registered receiver and starts playback.'
                    : 'Set GOOGLE_CAST_RECEIVER_APP_ID on the server, or bookmark '
                        'the receiver page on your TV browser as a fallback.',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              if (url != null && url.isNotEmpty) ...[
                const SizedBox(height: 10),
                SelectableText(
                  url,
                  style: TextStyle(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

Future<Map<String, dynamic>?> fetchCastReceiverConfig(
  HomeCinemaClient client,
) =>
    castPlaybackConfig(client);
