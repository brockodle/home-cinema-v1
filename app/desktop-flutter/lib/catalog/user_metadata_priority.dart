import '../api/homecinema_client.dart';

import 'metadata_apply_coordinator.dart';

/// Best-effort: cancel in-flight category refresh / bulk catalog work so Fix metadata
/// is not stuck behind interactive collection refreshes for minutes.
Future<void> preemptUserMetadataCatalogWork(HomeCinemaClient client) async {
  try {
    await client.libraryCatalogPreemptUserPriority();
  } catch (_) {
    /* offline — still run user action */
  }
}

/// Pause server timer library walks (when not already paused) and preempt catalog bulk work.
Future<T> withUserMetadataPriority<T>(
  HomeCinemaClient client,
  Future<T> Function() action, {
  bool serverAlreadyPaused = false,
  void Function(bool paused)? onPauseStateChanged,
}) async {
  await preemptUserMetadataCatalogWork(client);
  var weSetPause = false;
  if (!serverAlreadyPaused) {
    try {
      final m = await client.libraryCatalogBackgroundPauseSet(paused: true);
      if (m['paused'] == true) {
        weSetPause = true;
        onPauseStateChanged?.call(true);
      }
    } catch (_) {
      /* offline — still run action */
    }
  }
  try {
    return await action();
  } finally {
    if (weSetPause) {
      try {
        await client.libraryCatalogBackgroundPauseSet(paused: false);
        onPauseStateChanged?.call(false);
      } catch (_) {
        /* best-effort */
      }
    }
  }
}

/// Serialized user metadata / catalog patch work with server preemption and background pause.
Future<T> enqueueUserMetadataWork<T>(
  HomeCinemaClient client,
  Future<T> Function() action, {
  bool serverAlreadyPaused = false,
  void Function(bool paused)? onPauseStateChanged,
}) {
  return MetadataApplyCoordinator.instance.enqueue(
    () => withUserMetadataPriority(
      client,
      action,
      serverAlreadyPaused: serverAlreadyPaused,
      onPauseStateChanged: onPauseStateChanged,
    ),
  );
}
