import 'dart:async';

import 'package:dart_vlc/dart_vlc.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'app.dart';
import 'config.dart';
import 'playback/app_quit.dart';
import 'playback/dart_vlc_native_reset.dart';
import 'system/app_crash_log.dart';

Future<void> main() async {
  await runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    AppCrashLog.installHandlers();
    loadInstallEnv();
    AppQuit.register();
    unawaited(AppCrashLog.logSessionStart());
    if (homecinemaUsesMediaKit()) {
      MediaKit.ensureInitialized();
      // NativeReferenceHolder quits stale mpv handles asynchronously on hot restart.
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    if (homecinemaShouldInitializeDartVlc()) {
      DartVLC.initialize();
      // Hot restart leaves native libVLC players alive; clear them before UI
      // rebuilds or stale video callbacks crash the Linux embedder.
      await resetDartVlcNativePlayers();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    runApp(const HomeCinemaDesktopApp());
  }, (error, stack) {
    unawaited(AppCrashLog.append('ZONE', '$error', stack));
  });
}
