import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Tear down every native dart_vlc Player + Flutter texture left from a previous
/// Dart isolate. Flutter hot restart does not dispose platform players, so
/// video frame callbacks keep marking textures on a dead registrar and kill the
/// embedder — while orphan audio keeps playing.
Future<void> resetDartVlcNativePlayers() async {
  try {
    await const MethodChannel('dart_vlc').invokeMethod<void>('PlayersReset');
  } catch (e) {
    debugPrint('[Home Cinema] dart_vlc PlayersReset failed: $e');
  }
}
