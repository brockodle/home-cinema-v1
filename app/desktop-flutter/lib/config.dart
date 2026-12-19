import 'dart:io';

import 'package:media_kit_video/media_kit_video.dart';

import 'config/install_env.dart';

export 'config/install_env.dart' show loadInstallEnv;

/// Default API host when unset (NAS `home_cinema_server` on the LAN).
const String kHomeCinemaDefaultBaseUrl = 'http://nas.example:8787';

/// Base URL for the Home Cinema server (no trailing slash).
///
/// **Runtime wins over compile-time:** install `.env` / process environment first,
/// then `--dart-define=HOMECINEMA_BASE_URL=…` from the release build, then
/// [kHomeCinemaDefaultBaseUrl]. Packaged builds bake a default at compile time;
/// `deploy/bin/homecinema-app` must still be able to override via `.env`.
String homecinemaBaseUrl() {
  final env = installEnvLookup('HOMECINEMA_BASE_URL');
  if (env.isNotEmpty) {
    return env.replaceAll(RegExp(r'/+$'), '');
  }
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_BASE_URL',
    defaultValue: '',
  );
  if (fromDefine.isNotEmpty) {
    return fromDefine.replaceAll(RegExp(r'/+$'), '');
  }
  return kHomeCinemaDefaultBaseUrl;
}

/// True when the API is not on loopback (remote NAS server).
bool homecinemaApiHostIsRemote() {
  try {
    final h = Uri.parse(homecinemaBaseUrl()).host.toLowerCase();
    return h != '127.0.0.1' && h != 'localhost' && h != '::1';
  } catch (_) {
    return true;
  }
}

String _firstNonEmptyEnv(String a, String b, [String c = '']) {
  for (final v in [a, b, c]) {
    final t = v.trim();
    if (t.isNotEmpty) return t;
  }
  return '';
}

/// NAS SSH host for direct file playback (`LIBRARY_SSH_HOST` / `SSH_LIBRARY_HOST`).
String homecinemaLibrarySshHost() {
  final fromEnv = _firstNonEmptyEnv(
    installEnvLookup('LIBRARY_SSH_HOST'),
    installEnvLookup('SSH_LIBRARY_HOST'),
  );
  if (fromEnv.isNotEmpty) return fromEnv;
  const fromDefine = String.fromEnvironment(
    'LIBRARY_SSH_HOST',
    defaultValue: '',
  );
  if (fromDefine.isNotEmpty) return fromDefine.trim();
  return '';
}

/// SSH login for libVLC SFTP direct play (falls back to SMB_USERNAME / SMB_PASSWORD).
({String user, String pass}) homecinemaLibrarySshUserPass() {
  var user = _firstNonEmptyEnv(
    installEnvLookup('LIBRARY_SSH_USER'),
    installEnvLookup('SSH_LIBRARY_USER'),
    installEnvLookup('SMB_USERNAME'),
  );
  if (user.isEmpty) {
    const userDef = String.fromEnvironment(
      'LIBRARY_SSH_USER',
      defaultValue: '',
    );
    if (userDef.isNotEmpty) user = userDef;
  }
  var pass = _firstNonEmptyEnv(
    installEnvLookup('LIBRARY_SSH_PASSWORD'),
    installEnvLookup('SSH_LIBRARY_PASSWORD'),
    installEnvLookup('SMB_PASSWORD'),
  );
  if (pass.isEmpty) {
    const passDef = String.fromEnvironment(
      'LIBRARY_SSH_PASSWORD',
      defaultValue: '',
    );
    if (passDef.isNotEmpty) pass = passDef;
  }
  if (pass.isEmpty) {
    pass = _homecinemaReadSshOrSmbPasswordFile();
  }
  return (
    user: _normalizeVlcSmbUsername(user),
    pass: _normalizeVlcSmbPassword(pass),
  );
}

bool homecinemaLibrarySshConfigured() =>
    homecinemaLibrarySshHost().isNotEmpty;

/// libVLC argv for SFTP/SSH direct play (`--sftp-user` / `--sftp-pwd`).
List<String> homecinemaVlcSftpCredentialArgv() {
  final cred = homecinemaLibrarySshUserPass();
  final out = <String>[];
  if (cred.user.isNotEmpty) {
    out.add('--sftp-user');
    out.add(cred.user);
  }
  if (cred.pass.isNotEmpty) {
    out.add('--sftp-pwd');
    out.add(cred.pass);
  }
  return out;
}

/// Prefer SSH/SFTP direct play over HTTP Range when credentials exist.
bool homecinemaPlaybackPreferDirectNetwork() =>
    homecinemaLibrarySshConfigured() ||
    homecinemaPlaybackPreferDirectPlay();

/// Rewrites HTTP URLs passed to **libVLC / dart_vlc** (and media_kit) when the API base is
/// loopback: some Linux builds log `cannot connect to 127.0.0.1:PORT` even though Dart’s
/// `HttpClient` to the same host succeeds — `localhost` often fixes it.
///
/// Set **`HOMECINEMA_VLC_HTTP_BASE_URL`** (or `--dart-define=…`) to `http://localhost:8787`
/// or your LAN IP (e.g. `http://192.168.1.10:8787`) if the player process must reach the API
/// on a different interface than `127.0.0.1`. Only `http(s)` URLs are changed; `smb://` is
/// returned unchanged.
String homecinemaRewriteHttpPlaybackUrlForVlc(String playbackUrl) {
  final t = playbackUrl.trim();
  if (t.isEmpty || !t.toLowerCase().startsWith('http')) return playbackUrl;

  final envExplicit = installEnvLookup('HOMECINEMA_VLC_HTTP_BASE_URL');
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_VLC_HTTP_BASE_URL',
    defaultValue: '',
  );
  final explicit =
      envExplicit.isNotEmpty ? envExplicit : fromDefine;

  Uri target;
  try {
    target = Uri.parse(t);
  } catch (_) {
    return playbackUrl;
  }

  if (explicit.isNotEmpty) {
    try {
      final o = Uri.parse(explicit.replaceAll(RegExp(r'/+$'), ''));
      return target.replace(
        scheme: o.scheme,
        host: o.host,
        port: o.hasPort ? o.port : target.port,
        userInfo: o.userInfo.isNotEmpty ? o.userInfo : target.userInfo,
      ).toString();
    } catch (_) {
      /* fall through */
    }
  }

  final h = target.host.toLowerCase();
  if (h == '127.0.0.1' || h == '::1') {
    try {
      return target.replace(host: 'localhost').toString();
    } catch (_) {
      return playbackUrl;
    }
  }
  return playbackUrl;
}

/// Initial **video output** width/height sent to media_kit native `VideoOutputManager.Create`.
///
/// When both are **null**, media_kit passes the literal string **`"null"`** to native code; on
/// some **Linux / Wayland** stacks the EGL surface stays **1×1**, logs show
/// `VideoOutput.Resize` with `width: 1, height: 1`, and frames never appear. Non-null defaults
/// fix that; real video size still applies once decoded (`VideoParams`).
///
/// Override with `HOMECINEMA_MPV_EMBED_TEXTURE_WIDTH` / `_HEIGHT` (e.g. `1920` / `1080`).
int homecinemaMpvEmbedTextureInitialWidth() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_MPV_EMBED_TEXTURE_WIDTH',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_MPV_EMBED_TEXTURE_WIDTH']?.trim() ??
          '');
  if (raw.isEmpty) return 1280;
  final n = int.tryParse(raw);
  if (n == null || n < 320) return 1280;
  return n > 4096 ? 4096 : n;
}

/// See [homecinemaMpvEmbedTextureInitialWidth].
int homecinemaMpvEmbedTextureInitialHeight() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_MPV_EMBED_TEXTURE_HEIGHT',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_MPV_EMBED_TEXTURE_HEIGHT']?.trim() ??
          '');
  if (raw.isEmpty) return 720;
  final n = int.tryParse(raw);
  if (n == null || n < 240) return 720;
  return n > 2160 ? 2160 : n;
}

/// `VideoControllerConfiguration.enableHardwareAcceleration` (GPU texture path).
///
/// Set **`HOMECINEMA_MPV_EMBED_NO_HWACCEL=1`** when logs show **EGL display or context is invalid**
/// and video stays black — forces software rendering for the embedded surface.
bool homecinemaMpvEmbedVideoHwAccel() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_MPV_EMBED_NO_HWACCEL',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_MPV_EMBED_NO_HWACCEL']?.trim() ?? '');
  if (raw.isEmpty) return true;
  switch (raw.toLowerCase()) {
    case '1':
    case 'true':
    case 'yes':
    case 'on':
      return false;
    default:
      return true;
  }
}

/// Default [VideoControllerConfiguration] for embedded **media_kit** playback (SMB screen).
VideoControllerConfiguration homecinemaMpvEmbedVideoControllerConfiguration() {
  return VideoControllerConfiguration(
    hwdec: homecinemaMpvHwdec(),
    width: homecinemaMpvEmbedTextureInitialWidth(),
    height: homecinemaMpvEmbedTextureInitialHeight(),
    enableHardwareAcceleration: homecinemaMpvEmbedVideoHwAccel(),
  );
}

/// mpv `--hwdec` for media_kit ([VideoControllerConfiguration.hwdec]).
///
/// Set `HOMECINEMA_MPV_HWDEC` or `--dart-define=HOMECINEMA_MPV_HWDEC=...`
/// (e.g. `no`, `vaapi`, `auto`) to override.
///
/// On Linux, when unset, defaults to `vaapi` (hardware decode enforced).
String? homecinemaMpvHwdec() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_MPV_HWDEC',
    defaultValue: '',
  );
  if (fromDefine.isNotEmpty) {
    return fromDefine;
  }
  final env = Platform.environment['HOMECINEMA_MPV_HWDEC'];
  if (env != null && env.trim().isNotEmpty) {
    return env.trim();
  }
  if (Platform.isLinux) {
    return 'vaapi';
  }
  return null;
}

/// **Seconds** for libmpv / mpv **`network-timeout`** (stall on TCP read before abort).
///
/// **media_kit** initializes embedded libmpv with **`network-timeout=5`**, which matches
/// repeating **`GET …/smb/file`** from the server every ~5s over slow NAS/SMB proxy paths.
/// Default **300** (5 minutes). Set `HOMECINEMA_MPV_NETWORK_TIMEOUT_SEC` or
/// `--dart-define=HOMECINEMA_MPV_NETWORK_TIMEOUT_SEC=…` (clamped **30–7200**).
int homecinemaMpvNetworkTimeoutSec() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_MPV_NETWORK_TIMEOUT_SEC',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_MPV_NETWORK_TIMEOUT_SEC']?.trim() ??
          '');
  if (raw.isEmpty) return 300;
  final n = int.tryParse(raw);
  if (n == null || n < 30) return 300;
  return n > 7200 ? 7200 : n;
}

/// When true, logs mpv sidecar start failures and optional mpv stderr (`HOMECINEMA_MPV_LOG=1`).
bool homecinemaMpvLogEnabled() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_MPV_LOG',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_MPV_LOG']?.trim() ?? '');
  if (raw.isEmpty) return false;
  switch (raw.toLowerCase()) {
    case '1':
    case 'true':
    case 'yes':
    case 'on':
      return true;
    default:
      return false;
  }
}

/// Extra argv inserted **after** `--hwdec` and **before** the media URL for the **mpv sidecar**
/// (system `mpv` on Linux). Helps HTTP→SMB proxy streams at **15–35 Mbps** avoid demuxer underrun.
///
/// When unset, [homecinemaMpvHighBitrateSidecarDefaults] apply unless disabled with
/// `HOMECINEMA_MPV_HIGH_BITRATE_DEFAULTS=0`.
///
/// Space-separated flags, e.g. `--demuxer-max-bytes=1GiB --cache=yes`.
List<String> homecinemaMpvSidecarExtraArgs() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_MPV_EXTRA_ARGS',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_MPV_EXTRA_ARGS']?.trim() ?? '');
  if (raw.isNotEmpty) {
    return raw.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  }
  if (!homecinemaMpvHighBitrateSidecarDefaultsEnabled()) {
    final af = homecinemaMpvAudioFilterChain();
    if (af != null && af.isNotEmpty) {
      return ['--af=$af'];
    }
    return const [];
  }
  final nt = homecinemaMpvNetworkTimeoutSec();
  final out = <String>[
    '--demuxer-max-bytes=512MiB',
    '--demuxer-readahead-secs=120',
    '--cache=yes',
    '--stream-buffer-size=64MiB',
    '--network-timeout=$nt',
  ];
  final af = homecinemaMpvAudioFilterChain();
  if (af != null && af.isNotEmpty) {
    out.add('--af=$af');
  }
  return out;
}

bool homecinemaMpvHighBitrateSidecarDefaultsEnabled() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_MPV_HIGH_BITRATE_DEFAULTS',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_MPV_HIGH_BITRATE_DEFAULTS']?.trim() ??
          '');
  if (raw.isEmpty) return true;
  switch (raw.toLowerCase()) {
    case '0':
    case 'false':
    case 'no':
    case 'off':
      return false;
    default:
      return true;
  }
}

/// [media_kit] `PlayerConfiguration.bufferSize` for embedded libmpv (bytes).
int homecinemaMpvMediaKitBufferBytes() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_MPV_MEDIA_KIT_BUFFER_BYTES',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_MPV_MEDIA_KIT_BUFFER_BYTES']?.trim() ??
          '');
  if (raw.isEmpty) {
    return 192 * 1024 * 1024;
  }
  final n = int.tryParse(raw);
  if (n == null || n < 32 * 1024 * 1024) {
    return 192 * 1024 * 1024;
  }
  return n > 512 * 1024 * 1024 ? 512 * 1024 * 1024 : n;
}

/// When true, allow server `?remux=1` for track selection / mpv watchdog fallback.
/// Default **off** — SFTP direct play + post-open audio track; subtitles via SRT overlay.
bool homecinemaAllowTrackRemux() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_ALLOW_TRACK_REMUX',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_ALLOW_TRACK_REMUX']?.trim() ?? '');
  if (raw.isEmpty) return false;
  switch (raw.toLowerCase()) {
    case '1':
    case 'true':
    case 'yes':
    case 'on':
      return true;
    default:
      return false;
  }
}

/// Server remux (`?remux=1`) allowed for watchdog / track-driven paths.
bool homecinemaPlaybackRemuxAllowed() =>
    homecinemaAllowTrackRemux() && !homecinemaPlaybackRemuxFallbackDisabled();

/// When true, never switches to server `?remux=1` from watchdog or decoder errors (direct HTTP / smb only).
bool homecinemaPlaybackRemuxFallbackDisabled() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_DISABLE_REMUX_FALLBACK',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_DISABLE_REMUX_FALLBACK']?.trim() ??
          '');
  if (raw.isEmpty) return false;
  switch (raw.toLowerCase()) {
    case '1':
    case 'true':
    case 'yes':
    case 'on':
      return true;
    default:
      return false;
  }
}

/// When **true** on Linux, **system mpv** runs in a **separate window** (JSON IPC for Flutter transport).
///
/// Default is **false**: **media_kit** (embedded libmpv) plays **in the Flutter window** over HTTP.
///
/// Set `HOMECINEMA_MPV_SIDECAR=1` or `--dart-define=HOMECINEMA_MPV_SIDECAR=1` for the sidecar.
bool homecinemaMpvSidecarEnabled() {
  if (!Platform.isLinux) return false;
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_MPV_SIDECAR',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_MPV_SIDECAR']?.trim() ?? '');
  if (raw.isEmpty) return false;
  switch (raw.toLowerCase()) {
    case '1':
    case 'true':
    case 'yes':
    case 'on':
      return true;
    default:
      return false;
  }
}

/// In-app video backend for library playback.
///
/// Set `HOMECINEMA_PLAYER_ENGINE` or `--dart-define=HOMECINEMA_PLAYER_ENGINE=...`
/// to `vlc`, `mpv`, or `auto`.
///
/// **Default on Linux/Windows:** **vlc** Soft Stack ([dart_vlc] Soft Texture) with
/// direct SFTP/SMB. Soft Texture present uses owned double-buffer RGBA (still CPU
/// upload). **mpv** Soft Stack (media_kit + `hwdec`) stays **opt-in** until scrub /
/// disposal / storage gates are proven on a machine with
/// [`HOMECINEMA_DIRECT_MOUNT_ROOT`] OS-mounted `file://` (not HTTP-as-primary).
/// Without a mount, mpv falls back to HTTP Range.
///
/// macOS always uses **mpv** (dart_vlc has no macOS plugin).
enum HomeCinemaPlayerEngine { vlc, mpv }

HomeCinemaPlayerEngine homecinemaPlayerEngine() {
  if (Platform.isMacOS) {
    return HomeCinemaPlayerEngine.mpv;
  }
  // Runtime env / install .env wins so packaged Soft Stack GPU opt-in works
  // without a rebuild. Soft Stack GPU (mpv) stays opt-in — VLC remains default.
  final fromEnv =
      Platform.environment['HOMECINEMA_PLAYER_ENGINE']?.trim() ?? '';
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_PLAYER_ENGINE',
    defaultValue: '',
  );
  final raw = fromEnv.isNotEmpty
      ? fromEnv
      : (fromDefine.isNotEmpty ? fromDefine.trim() : '');
  if (raw.isEmpty || raw.toLowerCase() == 'auto') {
    return HomeCinemaPlayerEngine.vlc;
  }
  switch (raw.toLowerCase()) {
    case 'mpv':
      return HomeCinemaPlayerEngine.mpv;
    case 'vlc':
      return HomeCinemaPlayerEngine.vlc;
    default:
      return HomeCinemaPlayerEngine.vlc;
  }
}

/// Whether embedded **media_kit** / libmpv should be initialized at startup.
bool homecinemaUsesMediaKit() =>
    homecinemaPlayerEngine() == HomeCinemaPlayerEngine.mpv;

/// When true, **Play** / continue-watching use **standalone VLC** with `smb://`
/// instead of the in-window player (HTTP + media_kit / optional embedded libVLC).
///
/// Set `HOMECINEMA_PLAYBACK_EXTERNAL_VLC=1` or `--dart-define=HOMECINEMA_PLAYBACK_EXTERNAL_VLC=1`.
bool homecinemaPlaybackPreferExternalVlc() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_PLAYBACK_EXTERNAL_VLC',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_PLAYBACK_EXTERNAL_VLC']?.trim() ?? '');
  if (raw.isEmpty) return false;
  switch (raw.toLowerCase()) {
    case '1':
    case 'true':
    case 'yes':
    case 'on':
      return true;
    default:
      return false;
  }
}

/// Extra libVLC CLI flags for SMB/HTTP playback (Linux/Windows VLC engine).
///
/// Space-separated, e.g. `--avcodec-hw=none`. See `vlc -H`.
String homecinemaVlcExtraArgsRaw() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_VLC_EXTRA_ARGS',
    defaultValue: '',
  );
  if (fromDefine.isNotEmpty) return fromDefine.trim();
  return Platform.environment['HOMECINEMA_VLC_EXTRA_ARGS']?.trim() ?? '';
}

/// When true, apply conservative loudness leveling (libVLC `normvol`, mpv `acompressor`).
///
/// Default **on**. Set `HOMECINEMA_AUDIO_NORMALIZE=0` (or `false` / `off` / `no`) to disable.
bool homecinemaAudioNormalizeEnabled() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_AUDIO_NORMALIZE',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_AUDIO_NORMALIZE']?.trim() ?? '');
  if (raw.isEmpty) return true;
  switch (raw.toLowerCase()) {
    case '0':
    case 'false':
    case 'no':
    case 'off':
      return false;
    default:
      return true;
  }
}

/// [homecinemaVlcExtraArgsRaw] plus optional normalize filter when enabled.
String homecinemaVlcEffectiveExtraArgsRaw() {
  final base = homecinemaVlcExtraArgsRaw();
  if (!homecinemaAudioNormalizeEnabled()) return base;
  if (base.contains('audio-filter')) return base;
  // normvol + compressor: bring quiet masters up toward a consistent dialog level.
  const norm = '--audio-filter=normvol,compressor';
  return base.isEmpty ? norm : '$base $norm';
}

/// mpv `--af=` chain when [homecinemaAudioNormalizeEnabled]; override with `HOMECINEMA_MPV_AUDIO_FILTER`.
String? homecinemaMpvAudioFilterChain() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_MPV_AUDIO_FILTER',
    defaultValue: '',
  );
  final explicit = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_MPV_AUDIO_FILTER']?.trim() ?? '');
  if (explicit.isNotEmpty) return explicit;
  if (!homecinemaAudioNormalizeEnabled()) return null;
  // Realtime leveling (avoid loudnorm — multi-second look-ahead).
  return 'dynaudnorm=f=75:g=12:p=0.9,volume=1.25';
}

/// libVLC audio output module (`-A` / `--aout`).
///
/// Set `HOMECINEMA_VLC_AOUT` or `--dart-define=HOMECINEMA_VLC_AOUT=...`
/// to `pulse`, `alsa`, `any`, etc. See `vlc -H` (`--aout`).
///
/// When empty, no `--aout` is added.
String homecinemaVlcAout() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_VLC_AOUT',
    defaultValue: '',
  );
  if (fromDefine.isNotEmpty) return fromDefine.trim();
  return Platform.environment['HOMECINEMA_VLC_AOUT']?.trim() ?? '';
}

/// When true, libVLC starts with `--no-audio` (isolates video/network issues).
bool homecinemaVlcDisableAudio() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_VLC_DISABLE_AUDIO',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_VLC_DISABLE_AUDIO']?.trim() ?? '');
  if (raw.isEmpty) return false;
  switch (raw.toLowerCase()) {
    case '1':
    case 'true':
    case 'yes':
    case 'on':
      return true;
    default:
      return false;
  }
}

/// Optional `:audio-track=N` suffix for the stream MRL (0-based track id in libVLC).
///
/// Use when the default track is lossless (e.g. TrueHD) and fails to open audio
/// out; try `1` or `2` if the file has a separate AC-3/E-AC-3 track.
int? homecinemaVlcAudioTrackIndex() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_VLC_AUDIO_TRACK',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_VLC_AUDIO_TRACK']?.trim() ?? '');
  if (raw.isEmpty) return null;
  final n = int.tryParse(raw);
  if (n == null || n < 0) return null;
  return n;
}

/// Same idea as [server/src/smb-credential-normalize.ts]: `.env` / shell can leave
/// **extra matching quotes** around values (e.g. `SMB_PASSWORD="'secret'"`), which
/// Node’s dotenv + our server normalizer remove — but `Platform.environment` may
/// still contain them for the Flutter process, breaking libVLC `--smb-pwd`.
String _stripUtf8Bom(String s) {
  if (s.isNotEmpty && s.codeUnitAt(0) == 0xfeff) {
    return s.substring(1);
  }
  return s;
}

String? _stripMatchingOuterQuotesOnce(String s) {
  if (s.length < 2) return null;
  final a = s[0];
  final b = s[s.length - 1];
  if ((a == '"' && b == '"') || (a == "'" && b == "'")) {
    return s.substring(1, s.length - 1);
  }
  return null;
}

String _normalizeVlcSmbUsername(String raw) {
  var s = _stripUtf8Bom(raw);
  s = s.trim();
  for (var i = 0; i < 2; i++) {
    final inner = _stripMatchingOuterQuotesOnce(s);
    if (inner == null) break;
    s = inner;
  }
  return s;
}

String _normalizeVlcSmbPassword(String raw) {
  var s = raw.replaceAll('\r', '');
  s = _stripUtf8Bom(s);
  s = s.trim();
  for (var i = 0; i < 2; i++) {
    final inner = _stripMatchingOuterQuotesOnce(s);
    if (inner == null) break;
    s = inner;
  }
  return s;
}

String _normalizeVlcSmbDomain(String raw) {
  var s = raw.trim();
  for (var i = 0; i < 2; i++) {
    final inner = _stripMatchingOuterQuotesOnce(s);
    if (inner == null) break;
    s = inner;
  }
  return s;
}

/// SSH / SMB password file (matches dev launcher precedence).
String _homecinemaReadSshOrSmbPasswordFile() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_VLC_SMB_PASSWORD_FILE',
    defaultValue: '',
  );
  var path = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : _firstNonEmptyEnv(
          installEnvLookup('LIBRARY_SSH_PASSWORD_FILE'),
          installEnvLookup('SSH_LIBRARY_PASSWORD_FILE'),
          installEnvLookup('HOMECINEMA_VLC_SMB_PASSWORD_FILE'),
        );
  if (path.isEmpty) {
    path = installEnvLookup('SMB_PASSWORD_FILE');
  }
  if (path.isEmpty) return '';
  if (!path.startsWith('/')) {
    final base = installEnvDirectory();
    if (base != null && base.isNotEmpty) {
      path = '$base/$path';
    }
  }
  try {
    final file = File(path);
    if (!file.existsSync()) return '';
    var raw = file.readAsStringSync();
    if (raw.endsWith('\r\n')) {
      raw = raw.substring(0, raw.length - 2);
    } else if (raw.isNotEmpty && (raw.endsWith('\n') || raw.endsWith('\r'))) {
      raw = raw.substring(0, raw.length - 1);
    }
    return raw;
  } catch (_) {
    return '';
  }
}

/// Same password sources the Node server uses when `SMB_PASSWORD` is empty.
String _homecinemaReadVlcSmbPasswordFile() => _homecinemaReadSshOrSmbPasswordFile();

/// SMB user/pass for libVLC (`HOMECINEMA_VLC_SMB_*` / repo `.env` via run script).
///
/// When `HOMECINEMA_VLC_SMB_*` are empty, falls back to **`SMB_USERNAME` / `SMB_PASSWORD`**
/// so `flutter run` without `scripts/run-flutter-desktop.sh` still matches server `.env`.
///
/// Values are **normalized** like the server’s SMB client (trim, strip UTF-8 BOM,
/// strip up to two layers of matching outer `'` or `"`), so quoted `.env` lines
/// match Node + [normalizeSmbPassword] behavior.
///
/// When the password is still empty, reads **`SMB_PASSWORD_FILE`** (or
/// **`HOMECINEMA_VLC_SMB_PASSWORD_FILE`**).
({String user, String pass}) homecinemaVlcSmbUserPass() {
  const userDef = String.fromEnvironment(
    'HOMECINEMA_VLC_SMB_USER',
    defaultValue: '',
  );
  var user = userDef.isNotEmpty
      ? userDef
      : (Platform.environment['HOMECINEMA_VLC_SMB_USER']?.trim() ?? '');
  const passDef = String.fromEnvironment(
    'HOMECINEMA_VLC_SMB_PASSWORD',
    defaultValue: '',
  );
  var pass = passDef.isNotEmpty
      ? passDef
      : (Platform.environment['HOMECINEMA_VLC_SMB_PASSWORD'] ?? '');
  if (user.isEmpty) {
    user = Platform.environment['SMB_USERNAME']?.trim() ?? '';
  }
  if (pass.isEmpty) {
    pass = Platform.environment['SMB_PASSWORD'] ?? '';
  }
  if (pass.isEmpty) {
    pass = _homecinemaReadVlcSmbPasswordFile();
  }
  return (
    user: _normalizeVlcSmbUsername(user),
    pass: _normalizeVlcSmbPassword(pass),
  );
}

/// libVLC argv for SMB auth. The MRL stays **`smb://host/share/file`** (path only);
/// credentials are **not** embedded in the string so errors/logs don’t mix secrets with paths.
///
/// Set `HOMECINEMA_VLC_SMB_DOMAIN` (even to empty) for `--smb-domain` when needed.
List<String> homecinemaVlcCredentialArgv() {
  final cred = homecinemaVlcSmbUserPass();
  final out = <String>[];
  if (cred.user.isNotEmpty) {
    out.add('--smb-user');
    out.add(cred.user);
  }
  if (cred.pass.isNotEmpty) {
    out.add('--smb-pwd');
    out.add(cred.pass);
  }
  if (Platform.environment.containsKey('HOMECINEMA_VLC_SMB_DOMAIN')) {
    out.add('--smb-domain');
    out.add(_normalizeVlcSmbDomain(
      Platform.environment['HOMECINEMA_VLC_SMB_DOMAIN'] ?? '',
    ));
  } else {
    final smbDom = Platform.environment['SMB_DOMAIN'];
    if (smbDom != null) {
      out.add('--smb-domain');
      out.add(_normalizeVlcSmbDomain(smbDom));
    }
  }
  return out;
}

/// Optional libVLC **subtitle** track on the MRL (`:sub-track=N`, 0-based).
///
/// Set `HOMECINEMA_VLC_SUBTITLE_TRACK` when the default embedded subtitle is wrong
/// or off; `-1` disables forced selection (VLC default).
int? homecinemaVlcSubtitleTrackIndex() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_VLC_SUBTITLE_TRACK',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_VLC_SUBTITLE_TRACK']?.trim() ?? '');
  if (raw.isEmpty) return null;
  final n = int.tryParse(raw);
  if (n == null || n < -1) return null;
  return n;
}

/// Prefer `smb://…` MRLs for in-app playback instead of HTTP `/api/library/file`.
///
/// **Default is false (HTTP).** The Home Cinema server already reads your NAS over SMB;
/// the desktop app then streams bytes over HTTP with Range seeks — same files, reliable
/// embedded libVLC / media_kit. Embedded **music** playback uses HTTP by default as well
/// (direct `smb://` in libVLC can crash under heavy SMB use elsewhere).
///
/// Standalone **VLC.app** can open `smb://…` easily (keyring, full SMB stack). **Embedded**
/// libVLC inside Flutter often **cannot** match that (credentials, MRL parsing, libsmbclient
/// quirks) even though the path is “obviously” correct — that is a player embedding limit,
/// not your share layout.
///
/// Set `HOMECINEMA_PLAYBACK_PREFER_SMB=1` or `--dart-define=HOMECINEMA_PLAYBACK_PREFER_SMB=1`
/// to try direct `smb://` in-app anyway (set `HOMECINEMA_VLC_SMB_*` from repo `.env` via
/// `npm run desktop:native`, or export them yourself).
bool homecinemaPlaybackPreferDirectPlay() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_PLAYBACK_PREFER_SMB',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_PLAYBACK_PREFER_SMB']?.trim() ?? '');
  if (raw.isEmpty) return false;
  switch (raw.toLowerCase()) {
    case '1':
    case 'true':
    case 'yes':
    case 'on':
      return true;
    default:
      return false;
  }
}

/// Local OS mount root that mirrors NAS library paths for Soft Stack media_kit
/// `file://` direct play (`HOMECINEMA_DIRECT_MOUNT_ROOT`).
///
/// Example: NAS files live under `/mnt/media/movies2/…` and are also visible at the
/// same path (or under a cifs/gvfs mount). When unset, the app still accepts a
/// remote absolute path if that path already exists on this machine.
/// Never stages media into app disk caches.
String? homecinemaDirectMountRoot() {
  final fromEnv =
      Platform.environment['HOMECINEMA_DIRECT_MOUNT_ROOT']?.trim() ?? '';
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_DIRECT_MOUNT_ROOT',
    defaultValue: '',
  );
  final raw = fromEnv.isNotEmpty
      ? fromEnv
      : (fromDefine.isNotEmpty ? fromDefine.trim() : '');
  if (raw.isEmpty) return null;
  return raw;
}

/// Remote absolute path prefix stripped before joining under
/// [homecinemaDirectMountRoot] (default `/mnt`).
String homecinemaDirectMountRemotePrefix() {
  final fromEnv =
      Platform.environment['HOMECINEMA_DIRECT_MOUNT_REMOTE_PREFIX']?.trim() ??
          '';
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_DIRECT_MOUNT_REMOTE_PREFIX',
    defaultValue: '',
  );
  final raw = fromEnv.isNotEmpty
      ? fromEnv
      : (fromDefine.isNotEmpty ? fromDefine.trim() : '');
  if (raw.isEmpty) return '/mnt';
  return raw.startsWith('/') ? raw : '/$raw';
}

/// Linux: optional native X11 VIDEO sink + VAAPI (`set_xwindow`).
///
/// **Default off** — Soft Flutter `Texture` on Wayland (chrome/SRT Stack over
/// video). Opt in with `HOMECINEMA_VLC_X11_SINK=1` and `GDK_BACKEND=x11` when
/// revisiting hardware decode/display.
bool homecinemaVlcX11SinkEnabled() {
  try {
    if (!Platform.isLinux) return false;
  } catch (_) {
    return false;
  }
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_VLC_X11_SINK',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_VLC_X11_SINK']?.trim() ?? '');
  if (raw.isEmpty) return false;
  switch (raw.toLowerCase()) {
    case '1':
    case 'true':
    case 'on':
    case 'yes':
      return true;
    case '0':
    case 'false':
    case 'off':
    case 'no':
      return false;
    default:
      return false;
  }
}

/// Milliseconds for libVLC `--network-caching` (HTTP byte-range from Home Cinema).
int homecinemaVlcNetworkCachingMs() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_VLC_NETWORK_CACHING_MS',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_VLC_NETWORK_CACHING_MS']?.trim() ??
          '');
  if (raw.isEmpty) return 15000;
  final n = int.tryParse(raw);
  if (n == null || n < 1000) return 15000;
  return n > 120000 ? 120000 : n;
}

/// Whether to call `DartVLC.initialize()` at startup.
///
/// **Required** when `HOMECINEMA_PLAYER_ENGINE=vlc` on Linux/Windows so embedded
/// `PlayerVlcPane` works without a separate `HOMECINEMA_EMBEDDED_PLAYER` flag.
///
/// `HOMECINEMA_EMBEDDED_PLAYER=1` still forces init on Linux/Windows when the engine
/// is **not** mpv (legacy), but the VLC engine path alone is sufficient.
bool homecinemaShouldInitializeDartVlc() {
  try {
    if (Platform.isLinux || Platform.isWindows) {
      if (homecinemaPlayerEngine() == HomeCinemaPlayerEngine.vlc) {
        return true;
      }
    }
  } catch (_) {}
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_EMBEDDED_PLAYER',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_EMBEDDED_PLAYER']?.trim() ?? '');
  if (raw.isEmpty) return false;
  switch (raw.toLowerCase()) {
    case '1':
    case 'true':
    case 'yes':
    case 'on':
      try {
        if (Platform.isLinux || Platform.isWindows) {
          return homecinemaPlayerEngine() != HomeCinemaPlayerEngine.mpv;
        }
      } catch (_) {}
      return false;
    default:
      return false;
  }
}
