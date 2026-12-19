import 'package:flutter/material.dart';

import '../../catalog/playback_progress_repository.dart';
import '../../catalog/playback_watch_status.dart';

/// Rebuilds children when playback progress changes without invalidating parent grids.
class WatchStatusGridScope extends StatelessWidget {
  const WatchStatusGridScope({
    super.key,
    required this.repository,
    required this.builder,
  });

  final PlaybackProgressRepository repository;
  final Widget Function(BuildContext context, PlaybackProgressIndex index)
      builder;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: repository,
      builder: (context, _) =>
          builder(context, repository.index),
    );
  }
}
