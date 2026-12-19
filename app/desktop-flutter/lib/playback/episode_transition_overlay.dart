import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/loading/home_cinema_loader.dart';

/// Semi-transparent loader over the video pane during binge episode handoff.
class EpisodeTransitionOverlay extends StatelessWidget {
  const EpisodeTransitionOverlay({
    super.key,
    this.label = 'Loading next episode…',
  });

  final String label;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: ColoredBox(
          color: Colors.black.withValues(alpha: 0.45),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const HomeCinemaLoader(
                    size: HomeCinemaLoaderSize.medium,
                    color: Colors.white70,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
