import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../api/tv_client.dart';
import '../catalog/playback_remux.dart';
import '../playback/playback_progress.dart';
import '../playback/tv_episode.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.client,
    required this.root,
    required this.relativePath,
    required this.title,
    this.resumeSec,
  });

  final TvClient client;
  final int root;
  final String relativePath;
  final String title;
  final double? resumeSec;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player;
  late final VideoController _videoController;
  Timer? _progressTimer;
  bool _ready = false;
  String? _error;
  bool _showUpNext = false;
  int _upNextSec = 8;
  Timer? _upNextTimer;
  String? _nextPath;
  double? _catalogDurationSec;
  late final bool _useRemux;
  late final double _remuxStartSec;
  bool _handledNaturalEnd = false;
  bool _wasCompletedAtStart = false;
  bool _completedClearedForRewatch = false;

  @override
  void initState() {
    super.initState();
    _useRemux = playbackPrefersRemux(widget.relativePath);
    _remuxStartSec =
        _useRemux && widget.resumeSec != null && widget.resumeSec! > 0.05
            ? widget.resumeSec!
            : 0;
    _player = Player();
    _videoController = VideoController(_player);
    _nextPath = guessNextEpisodeRelativePath(widget.relativePath);
    unawaited(_startPlayback());
    _progressTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(_saveProgress());
    });
    _player.stream.completed.listen((done) {
      if (done && !_handledNaturalEnd) {
        unawaited(_onPlaybackEnded());
      }
    });
  }

  Future<void> _loadCatalogDuration() async {
    try {
      final bundle = await widget.client.libraryItemDetailBundle(
        root: widget.root,
        path: widget.relativePath,
      );
      final meta = bundle['meta'];
      final dur = bundle['durationSec'] ?? (meta is Map ? meta['durationSec'] : null);
      final n = dur is num ? dur.toDouble() : double.tryParse('$dur');
      if (n != null && n > 10 && mounted) {
        _catalogDurationSec = n;
      }
    } catch (_) {}
  }

  Future<void> _loadInitialProgress() async {
    try {
      final entries = await widget.client.libraryPlaybackProgressList();
      for (final e in entries) {
        final root = (e['root'] as num?)?.toInt();
        if (root != widget.root) continue;
        if ('${e['path'] ?? ''}' != widget.relativePath) continue;
        if (e['completed'] == true) _wasCompletedAtStart = true;
        return;
      }
    } catch (_) {}
  }

  Future<void> _startPlayback() async {
    try {
      await Future.wait([
        _loadCatalogDuration(),
        _loadInitialProgress(),
      ]);
      final url = widget.client.libraryFilePlaybackUrl(
        root: widget.root,
        path: widget.relativePath,
        remux: _useRemux,
        startSec: _remuxStartSec > 0.05 ? _remuxStartSec : null,
      );
      await _player.open(Media(url));
      if (!_useRemux && widget.resumeSec != null && widget.resumeSec! > 1) {
        await _player.seek(
          Duration(milliseconds: (widget.resumeSec! * 1000).round()),
        );
      }
      if (mounted) setState(() => _ready = true);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  double _absolutePositionSec() {
    final local = _player.state.position.inMilliseconds / 1000.0;
    if (_remuxStartSec > 0.05) return local + _remuxStartSec;
    return local;
  }

  double _effectiveDurationSec() {
    final playerDur = _player.state.duration.inMilliseconds / 1000.0;
    if (playerDur > 10) return playerDur;
    final cat = _catalogDurationSec;
    if (cat != null && cat > 10) return cat;
    return playerDur;
  }

  bool _shouldMarkCompleted() {
    return playbackShouldMarkCompleted(
      positionSec: _absolutePositionSec(),
      durationSec: _effectiveDurationSec(),
    );
  }

  Future<void> _saveProgress({bool allowComplete = false}) async {
    try {
      final pos = _absolutePositionSec();
      final dur = _effectiveDurationSec();
      if (pos < 0.5 && !allowComplete) return;
      final completed = allowComplete && _shouldMarkCompleted();
      final clearCompleted = !completed &&
          _wasCompletedAtStart &&
          !_completedClearedForRewatch &&
          pos >= 0.5;
      await widget.client.libraryPlaybackProgressPut(
        root: widget.root,
        path: widget.relativePath,
        positionSec: pos,
        durationSec: dur > 0 ? dur : null,
        completed: completed,
        clearCompleted: clearCompleted,
      );
      if (clearCompleted) _completedClearedForRewatch = true;
    } catch (_) {}
  }

  Future<void> _onPlaybackEnded() async {
    if (!_shouldMarkCompleted()) {
      // Remux/live streams can fire completed spuriously — keep in-progress only.
      await _saveProgress();
      return;
    }
    _handledNaturalEnd = true;
    await _saveProgress(allowComplete: true);
    if (_nextPath == null || !mounted) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    setState(() => _showUpNext = true);
    _upNextTimer?.cancel();
    _upNextSec = 8;
    _upNextTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _upNextSec -= 1);
      if (_upNextSec <= 0) {
        t.cancel();
        unawaited(_playNext());
      }
    });
  }

  Future<void> _playNext() async {
    final next = _nextPath;
    if (next == null || !mounted) return;
    if (_shouldMarkCompleted()) {
      await _saveProgress(allowComplete: true);
    } else {
      await _saveProgress();
    }
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          client: widget.client,
          root: widget.root,
          relativePath: next,
          title: widget.title,
        ),
      ),
    );
  }

  @override
  void dispose() {
    unawaited(_saveProgress());
    _progressTimer?.cancel();
    _upNextTimer?.cancel();
    _player.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.mediaPlayPause ||
        event.logicalKey == LogicalKeyboardKey.space ||
        event.logicalKey == LogicalKeyboardKey.enter) {
      _player.playOrPause();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
        event.logicalKey == LogicalKeyboardKey.mediaRewind) {
      final pos = _player.state.position;
      _player.seek(pos - const Duration(seconds: 10));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight ||
        event.logicalKey == LogicalKeyboardKey.mediaFastForward) {
      final pos = _player.state.position;
      _player.seek(pos + const Duration(seconds: 10));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape ||
        event.logicalKey == LogicalKeyboardKey.goBack) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (_error != null)
              Center(
                child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
              )
            else if (!_ready)
              const Center(child: CircularProgressIndicator())
            else
              Video(controller: _videoController),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black87, Colors.transparent],
                  ),
                ),
                child: Text(
                  widget.title,
                  style: const TextStyle(color: Colors.white, fontSize: 22),
                ),
              ),
            ),
            if (_showUpNext && _nextPath != null)
              Container(
                color: Colors.black54,
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Up next in $_upNextSec s',
                            style: const TextStyle(fontSize: 20),
                          ),
                          const SizedBox(width: 24),
                          TextButton(
                            onPressed: () {
                              _upNextTimer?.cancel();
                              Navigator.of(context).pop();
                            },
                            child: const Text('Cancel'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () {
                              _upNextTimer?.cancel();
                              unawaited(_playNext());
                            },
                            child: const Text('Play now'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
