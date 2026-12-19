import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../config.dart';

/// Append-only crash / fatal log under application support (`…/logs/app.log`).
abstract final class AppCrashLog {
  AppCrashLog._();

  static const _maxBytes = 2 * 1024 * 1024;
  static IOSink? _sink;
  static Future<void>? _openFuture;
  static String? _logPath;

  static String? get logPath => _logPath;

  static Future<void> ensureOpen() {
    return _openFuture ??= _open();
  }

  static Future<void> _open() async {
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory('${support.path}/logs');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final file = File('${dir.path}/app.log');
      _logPath = file.path;
      if (await file.exists() && await file.length() > _maxBytes) {
        final bak = File('${dir.path}/app.log.1');
        if (await bak.exists()) await bak.delete();
        await file.rename(bak.path);
      }
      _sink = file.openWrite(mode: FileMode.append);
    } catch (e, st) {
      debugPrint('[HomeCinema] crash log open failed: $e\n$st');
    }
  }

  static Future<void> append(String level, String message, [StackTrace? st]) async {
    await ensureOpen();
    final sink = _sink;
    if (sink == null) return;
    final ts = DateTime.now().toIso8601String();
    // Inline a short stack on the same line so a following native SEGV still
    // leaves a usable breadcrumb (flush of multi-line stacks can be lost).
    final stackOneLine = st == null
        ? ''
        : ' | ${st.toString().split('\n').take(6).join(' || ')}';
    sink.writeln('$ts [$level] $message$stackOneLine');
    if (st != null) sink.writeln(st);
    await sink.flush();
  }

  static Future<void> logSessionStart() async {
    final engine = homecinemaPlayerEngine().name;
    String host = '';
    try {
      host = Uri.parse(homecinemaBaseUrl()).host;
    } catch (_) {}
    final warn = engine != 'vlc' ? ' WARN: non-vlc engine override' : '';
    await append(
      'INFO',
      'session start engine=$engine host=$host '
      'os=${Platform.operatingSystem}$warn',
    );
  }

  static void installHandlers() {
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      unawaited(
        append(
          'FLUTTER',
          '${details.exceptionAsString()}',
          details.stack,
        ),
      );
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      unawaited(append('PLATFORM', '$error', stack));
      return true;
    };
  }
}
