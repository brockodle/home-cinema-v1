import '../config.dart';
import '../library/ssh_direct_play_url.dart';

/// libVLC input-item suffixes (`:audio-track=`, `:sub-track=`) work on some schemes
/// only; SFTP/SSH/HTTP treat them as part of the path and fail to open.
bool vlcMrlSupportsInputSuffixes(String mrl) {
  final l = mrl.trim().toLowerCase();
  return l.startsWith('file://');
}

bool playbackUrlLooksLikeDirectNetwork(String? url) {
  if (url == null || url.isEmpty) return false;
  final l = url.toLowerCase();
  return l.startsWith('smb://') ||
      l.startsWith('ssh://') ||
      l.startsWith('sftp://') ||
      l.startsWith('file://');
}

/// Whether track prefs would need server remux.
///
/// Embedded text subtitles are extracted to an SRT overlay and no longer require
/// remux. Remux is only used for codec/container compatibility (and optional
/// audio remix) when [homecinemaAllowTrackRemux] is enabled elsewhere.
bool playbackPrefsNeedHttpRemux({
  required bool subtitlesOff,
  int? subtitleStreamIndex,
  int? audioStreamIndex,
}) {
  return false;
}

/// Result of preparing a libVLC network open for [url].
class VlcOpenTarget {
  const VlcOpenTarget({
    required this.mrl,
    this.audioTrackAfterOpen,
  });

  /// Clean MRL passed to `Media.network` (may include `:input-slave=` for SRT).
  final String mrl;

  /// When set, call `Player.setAudioTrack` after open (not valid as MRL suffix on SFTP).
  final int? audioTrackAfterOpen;
}

/// Build libVLC open parameters from a playback URL and optional track prefs.
VlcOpenTarget buildVlcOpenTarget({
  required String url,
  int? audioStreamIndex,
  int? subtitleStreamIndex,
  String? subtitleSideloadPath,
  String? sshUser,
  String? sshPassword,
}) {
  var mrl = url.trim();
  if (mrl.isEmpty) {
    return const VlcOpenTarget(mrl: '');
  }
  final lower = mrl.toLowerCase();
  if (lower.startsWith('ssh://') || lower.startsWith('sftp://')) {
    mrl = directPlayUrlToVlcMrl(
      mrl,
      sshUser: sshUser,
      sshPassword: sshPassword,
    );
  }

  final audio = audioStreamIndex ?? homecinemaVlcAudioTrackIndex();
  int? audioAfterOpen;
  if (audio != null) {
    if (vlcMrlSupportsInputSuffixes(mrl) && !mrl.contains(':audio-track=')) {
      mrl = '$mrl:audio-track=$audio';
    } else if (!vlcMrlSupportsInputSuffixes(mrl)) {
      audioAfterOpen = audio;
    }
  }

  if (vlcMrlSupportsInputSuffixes(mrl)) {
    final sub = subtitleStreamIndex;
    if (sub != null) {
      if (sub >= 0 && !mrl.contains(':sub-track=')) {
        mrl = '$mrl:sub-track=$sub';
      }
    } else {
      final envSub = homecinemaVlcSubtitleTrackIndex();
      if (envSub != null && envSub >= 0 && !mrl.contains(':sub-track=')) {
        mrl = '$mrl:sub-track=$envSub';
      }
    }
  }

  // Sideload extracted/online SRT onto HTTP/file MRLs (SFTP cannot use suffixes).
  final slavePath = subtitleSideloadPath?.trim() ?? '';
  if (slavePath.isNotEmpty) {
    final lower = mrl.toLowerCase();
    final canSlave = lower.startsWith('file://') ||
        lower.startsWith('http://') ||
        lower.startsWith('https://');
    if (canSlave && !mrl.contains(':input-slave=')) {
      final uri = Uri.file(slavePath).toString();
      mrl = '$mrl:input-slave=$uri';
    }
  }

  return VlcOpenTarget(mrl: mrl, audioTrackAfterOpen: audioAfterOpen);
}
