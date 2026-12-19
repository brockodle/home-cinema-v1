import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import '../config.dart';

/// External **mpv** process with JSON IPC — Linux-only (Unix domain socket).
///
/// Video renders in mpv’s own window; Flutter keeps transport + progress via polling.
/// **Off by default** — enable with `HOMECINEMA_MPV_SIDECAR=1` (`config.dart`).
class MpvSidecarController {
  MpvSidecarController({this.onStateChanged});

  final void Function()? onStateChanged;

  Process? _process;
  Socket? _socket;
  String? _socketPath;
  StreamSubscription<List<int>>? _socketSub;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  int _reqId = 0;
  String _carry = '';
  bool _disposed = false;
  Timer? _pollTimer;
  Future<void> _ipcTail = Future.value();

  /// Playback clock from mpv (input timeline).
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool paused = true;
  bool eof = false;
  double volume = 100;

  bool get isActive => _process != null && _socket != null;

  static String? resolveMpvExecutable() {
    const fromDefine = String.fromEnvironment(
      'HOMECINEMA_MPV_PATH',
      defaultValue: '',
    );
    if (fromDefine.isNotEmpty) {
      final p = fromDefine.trim();
      if (File(p).existsSync()) return p;
    }
    for (final k in [
      'HOMECINEMA_MPV_PATH',
      'MPV_PATH',
    ]) {
      final v = Platform.environment[k]?.trim();
      if (v != null && v.isNotEmpty && File(v).existsSync()) return v;
    }
    final which = _which('mpv');
    if (which != null) return which;
    for (final p in ['/usr/bin/mpv', '/usr/local/bin/mpv']) {
      if (File(p).existsSync()) return p;
    }
    return null;
  }

  static String? _which(String bin) {
    try {
      final r = Process.runSync('which', [bin], runInShell: false);
      if (r.exitCode != 0) return null;
      final line = '${r.stdout}'.trim().split('\n').first.trim();
      if (line.isEmpty) return null;
      if (File(line).existsSync()) return line;
    } catch (_) {}
    return null;
  }

  StreamSubscription<List<int>>? _stderrSub;

  void _diag(String message) {
    if (!homecinemaMpvLogEnabled()) return;
    developer.log(message, name: 'hc_mpv_sidecar');
  }

  /// Starts mpv with [url] and opens IPC. Returns false if mpv is missing or IPC fails.
  Future<bool> start(
    String url, {
    String? subtitleFilePath,
  }) async {
    if (!Platform.isLinux) return false;
    final exe = resolveMpvExecutable();
    if (exe == null) {
      _diag('start failed: no mpv executable (PATH / HOMECINEMA_MPV_PATH / MPV_PATH)');
      return false;
    }

    await dispose();

    _disposed = false;
    _socketPath =
        '${Directory.systemTemp.path}/hc_mpv_${pid}_${DateTime.now().microsecondsSinceEpoch}.sock';

    try {
      final f = File(_socketPath!);
      if (await f.exists()) await f.delete();
    } catch (_) {}

    final hw = homecinemaMpvHwdec();
    final extra = homecinemaMpvSidecarExtraArgs();
    final sub = subtitleFilePath?.trim() ?? '';
    final args = <String>[
      '--no-terminal',
      '--force-window=yes',
      '--title=Home Cinema',
      if (hw != null && hw.isNotEmpty) '--hwdec=$hw',
      ...extra,
      if (sub.isNotEmpty) '--sub-file=$sub',
      '--input-ipc-server=$_socketPath',
      url,
    ];

    try {
      _process = await Process.start(
        exe,
        args,
        mode: ProcessStartMode.normal,
      );
      unawaited(_process!.stdin.close());
      unawaited(_process!.stdout.drain());
      final err = _process!.stderr;
      if (homecinemaMpvLogEnabled()) {
        _stderrSub = err.listen(
          (chunk) {
            final line = utf8.decode(chunk).trim();
            if (line.isNotEmpty) {
              _diag('mpv stderr: ${line.length > 800 ? '${line.substring(0, 800)}…' : line}');
            }
          },
          onError: (_) {},
        );
      } else {
        unawaited(err.drain());
      }
    } catch (e, st) {
      _diag('Process.start failed: $e\n$st');
      _process = null;
      return false;
    }

    var ready = false;
    for (var i = 0; i < 100; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
      if (_disposed) {
        await dispose();
        return false;
      }
      if (File(_socketPath!).existsSync()) {
        ready = true;
        break;
      }
    }
    if (!ready) {
      _diag(
        'IPC socket did not appear within ~4s at $_socketPath '
        '(Flatpak/sandbox, stale socket dir, or mpv exited immediately — check HOMECINEMA_MPV_LOG=1)',
      );
      await dispose();
      return false;
    }

    try {
      final addr = InternetAddress(
        _socketPath!,
        type: InternetAddressType.unix,
      );
      _socket = await Socket.connect(addr, 0);
    } catch (e, st) {
      _diag('Unix socket connect failed: $e\n$st');
      await dispose();
      return false;
    }

    _socketSub = _socket!.listen(
      _onSocketData,
      onDone: _onSocketDone,
      onError: (_, __) => _onSocketDone(),
    );

    _pollTimer = Timer.periodic(const Duration(milliseconds: 350), (_) {
      unawaited(_pollTick());
    });
    unawaited(_pollTick());

    return true;
  }

  Future<void> _pollTick() async {
    if (_disposed || _socket == null) return;
    try {
      final tp = await getProperty('time-pos');
      final dur = await getProperty('duration');
      final pa = await getProperty('pause');
      final ef = await getProperty('eof-reached');
      final vol = await getProperty('volume');
      if (_disposed) return;
      final tps = tp is num ? tp.toDouble() : 0.0;
      final durs = dur is num ? dur.toDouble() : 0.0;
      position = Duration(milliseconds: (tps * 1000).round());
      duration = Duration(milliseconds: (durs * 1000).round());
      paused = pa == true;
      eof = ef == true;
      if (vol is num) volume = vol.toDouble().clamp(0, 200);
      onStateChanged?.call();
    } catch (_) {}
  }

  Future<dynamic> getProperty(String name) async {
    final r = await _rawCommand(['get_property', name]);
    return r['data'];
  }

  Future<void> setPause(bool pause) async {
    await _rawCommand(['set_property', 'pause', pause]);
  }

  Future<void> cyclePause() async {
    await _rawCommand(['cycle', 'pause']);
  }

  Future<void> seekAbsolute(double seconds) async {
    await _rawCommand(['seek', seconds, 'absolute']);
  }

  Future<void> setVolume(double v) async {
    await _rawCommand(['set_property', 'volume', v.clamp(0, 130)]);
  }

  Future<void> loadFile(String url) async {
    await _rawCommand(['loadfile', url, 'replace']);
  }

  /// Attach an external SRT (or other sub) file to the current playback.
  Future<void> setSubFile(String path) async {
    final p = path.trim();
    if (p.isEmpty) return;
    await _rawCommand(['sub-add', p, 'select']);
  }

  Future<Map<String, dynamic>> _rawCommand(List<dynamic> args) {
    final result = Completer<Map<String, dynamic>>();
    _ipcTail = _ipcTail.then((_) async {
      if (_socket == null || _disposed) {
        if (!result.isCompleted) result.complete({});
        return;
      }
      final id = ++_reqId;
      final c = Completer<Map<String, dynamic>>();
      _pending[id] = c;
      final line =
          jsonEncode(<String, dynamic>{'command': args, 'request_id': id});
      try {
        _socket!.add(utf8.encode('$line\n'));
        await _socket!.flush();
      } catch (_) {
        _pending.remove(id);
        if (!result.isCompleted) result.complete({});
        return;
      }
      try {
        final m = await c.future.timeout(
          const Duration(seconds: 6),
          onTimeout: () {
            _pending.remove(id);
            return <String, dynamic>{};
          },
        );
        if (!result.isCompleted) result.complete(m);
      } catch (_) {
        _pending.remove(id);
        if (!result.isCompleted) result.complete({});
      }
    });
    return result.future;
  }

  void _onSocketData(List<int> data) {
    _carry += utf8.decode(data);
    while (true) {
      final ix = _carry.indexOf('\n');
      if (ix < 0) break;
      final line = _carry.substring(0, ix).trim();
      _carry = _carry.substring(ix + 1);
      if (line.isEmpty) continue;
      try {
        final j = jsonDecode(line);
        if (j is! Map<String, dynamic>) continue;
        final rid = j['request_id'];
        if (rid is int) {
          final c = _pending.remove(rid);
          if (c != null && !c.isCompleted) {
            c.complete(j);
          }
        }
      } catch (_) {}
    }
  }

  void _onSocketDone() {
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.complete(<String, dynamic>{});
      }
    }
    _pending.clear();
  }

  Future<void> dispose() async {
    _disposed = true;
    await _stderrSub?.cancel();
    _stderrSub = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    await _socketSub?.cancel();
    _socketSub = null;
    try {
      await _socket?.close();
    } catch (_) {}
    _socket = null;
    _onSocketDone();

    final proc = _process;
    _process = null;
    if (proc != null) {
      try {
        proc.kill(ProcessSignal.sigterm);
        await proc.exitCode.timeout(
          const Duration(seconds: 2),
          onTimeout: () {
            try {
              proc.kill(ProcessSignal.sigkill);
            } catch (_) {}
            return -1;
          },
        );
      } catch (_) {}
    }

    try {
      final p = _socketPath;
      if (p != null && File(p).existsSync()) {
        await File(p).delete();
      }
    } catch (_) {}
    _socketPath = null;
    _carry = '';
  }
}
