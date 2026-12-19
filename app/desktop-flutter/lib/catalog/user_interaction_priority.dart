import '../api/homecinema_client.dart';

import 'interaction_pause_controller.dart';
import 'library_user_priority_gate.dart';
import 'user_metadata_priority.dart';

/// User actions (menus, dialogs, cast picker) always preempt background catalog work.
Future<T> withUserInteractionPriority<T>(
  HomeCinemaClient client,
  Future<T> Function() action,
) {
  return LibraryUserPriorityGate.instance.runWithUserBusy(() async {
    return InteractionPauseController.instance.runWhilePaused(
      InteractionKind.user,
      () async {
        await preemptUserMetadataCatalogWork(client);
        return action();
      },
    );
  });
}
