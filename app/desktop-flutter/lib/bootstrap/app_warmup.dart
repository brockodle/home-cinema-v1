import 'dart:async';

import '../theme/app_typography.dart';

/// Progress snapshot during app startup warmup.
class WarmupProgress {
  const WarmupProgress({
    required this.fraction,
    required this.label,
  });

  final double fraction;
  final String label;
}

typedef WarmupProgressCallback = void Function(WarmupProgress progress);

/// Weighted startup steps before the library gate runs.
class AppWarmup {
  AppWarmup._();

  static const _steps = <_WarmupStep>[
    _WarmupStep('Loading fonts…', 0.35, preloadHomeCinemaFonts),
    _WarmupStep('Preparing interface…', 0.25, _primeInterface),
    _WarmupStep('Almost ready…', 0.40, _finalPause),
  ];

  static Future<void> run({WarmupProgressCallback? onProgress}) async {
    var done = 0.0;
    for (final step in _steps) {
      onProgress?.call(WarmupProgress(fraction: done, label: step.label));
      await step.run();
      done += step.weight;
      onProgress?.call(
        WarmupProgress(fraction: done.clamp(0.0, 1.0), label: step.label),
      );
    }
    onProgress?.call(const WarmupProgress(fraction: 1.0, label: 'Ready'));
  }

  static Future<void> _primeInterface() async {
    await Future<void>.delayed(const Duration(milliseconds: 16));
  }

  static Future<void> _finalPause() async {
    await Future<void>.delayed(const Duration(milliseconds: 8));
  }
}

class _WarmupStep {
  const _WarmupStep(this.label, this.weight, this.run);

  final String label;
  final double weight;
  final Future<void> Function() run;
}
