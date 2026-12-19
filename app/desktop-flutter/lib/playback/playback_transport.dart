import 'vlc_open_target.dart';

/// How video bytes reach the embedded player.
enum PlaybackTransportMode {
  /// libVLC over SFTP/SSH/SMB/file.
  directSftp,
  /// HTTP byte-range from Home Cinema API.
  httpRange,
  /// Server `?remux=1` fragmented MP4.
  remux,
}

PlaybackTransportMode playbackTransportFromUrl(String? url) {
  if (url == null || url.isEmpty) return PlaybackTransportMode.httpRange;
  final l = url.toLowerCase();
  if (l.contains('remux=1') || l.contains('remux=true')) {
    return PlaybackTransportMode.remux;
  }
  if (playbackUrlLooksLikeDirectNetwork(url)) {
    return PlaybackTransportMode.directSftp;
  }
  return PlaybackTransportMode.httpRange;
}

String playbackTransportLabel(PlaybackTransportMode mode) {
  return switch (mode) {
    PlaybackTransportMode.directSftp => 'SFTP',
    PlaybackTransportMode.httpRange => 'HTTP',
    PlaybackTransportMode.remux => 'remux',
  };
}

/// Initial play routing from detail/grid menus.
enum PlaybackTransportHint {
  direct,
  serverHttp,
  remux,
}
