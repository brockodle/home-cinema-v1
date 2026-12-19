import 'package:flutter/material.dart';

import '../../../theme/app_spacing.dart';

/// Full-screen loading chrome while the initial catalog loads.
class LibraryCatalogLoadingPanel extends StatelessWidget {
  const LibraryCatalogLoadingPanel({
    super.key,
    required this.headline,
    required this.statusLine,
    required this.progressValue,
    this.footnote,
  });

  final String headline;
  final String statusLine;
  final double? progressValue;
  final String? footnote;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.panelInset),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: CircularProgressIndicator()),
              const SizedBox(height: 16),
              Text(
                headline,
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text(
                statusLine,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(value: progressValue),
              if (footnote != null) ...[
                const SizedBox(height: 12),
                Text(
                  footnote!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Full-screen error when the initial catalog load fails.
class LibraryCatalogErrorPanel extends StatelessWidget {
  const LibraryCatalogErrorPanel({
    super.key,
    required this.error,
    required this.onRetry,
  });

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.panelInset),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('$error', textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: onRetry,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}
