import 'package:flutter/material.dart';

import '../theme/app_typography.dart';
import '../ui/loading/home_cinema_loader.dart';
import 'app_warmup.dart';

/// Branded splash shown during [AppWarmup] before library gate.
class AppSplashScreen extends StatelessWidget {
  const AppSplashScreen({
    super.key,
    required this.progress,
    required this.statusLabel,
  });

  final double progress;
  final String statusLabel;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: const Color(0xFF0A0C12),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'Home Cinema',
                  style: homeCinemaDisplayStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 48),
                HomeCinemaLoader(
                  size: HomeCinemaLoaderSize.large,
                  progress: progress.clamp(0.0, 1.0),
                ),
                const SizedBox(height: 24),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress.clamp(0.0, 1.0),
                    minHeight: 4,
                    backgroundColor: cs.surfaceContainerHighest,
                    color: cs.primary,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  statusLabel,
                  textAlign: TextAlign.center,
                  style: homeCinemaBodyStyle(
                    fontSize: 13,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
