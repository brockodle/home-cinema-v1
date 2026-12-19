import 'library_root.dart';

/// `ssh://host/mnt/share/file.mkv` — mirrors server [`sshPathToDirectPlayUrl`].
String sshPathToDirectPlayUrl(String host, String absolutePath) {
  final p = absolutePath.replaceAll('\\', '/');
  final abs = p.startsWith('/') ? p : '/$p';
  final hostPart = host.contains(':') ? '[$host]' : host;
  return 'ssh://$hostPart$abs';
}

/// Join POSIX absolute base + catalog-relative path.
String posixJoinAbsoluteBase(String basePath, String rel) {
  final b = basePath.replaceAll(RegExp(r'/+$'), '');
  final r = rel.replaceAll(RegExp(r'^/+'), '');
  if (b.isEmpty && r.isEmpty) return '/';
  if (b.isEmpty) return '/$r';
  if (r.isEmpty) return b.startsWith('/') ? b : '/$b';
  final joined = '${b.startsWith('/') ? b : '/$b'}/$r';
  return joined.replaceAll(RegExp(r'/+'), '/');
}

/// Build `ssh://…` for a local/ssh library root + catalog-relative path.
String? sshDirectPlayUrlFromRootEntry(
  LibraryRootEntry entry,
  String relativePath, {
  required String sshHost,
}) {
  final host = sshHost.trim();
  if (host.isEmpty) return null;
  final base = entry.absoluteBasePath;
  if (base == null || base.isEmpty) return null;
  try {
    safeRelativeLibraryPath(relativePath);
    final abs = posixJoinAbsoluteBase(base, relativePath);
    return sshPathToDirectPlayUrl(host, abs);
  } catch (_) {
    return null;
  }
}

/// `file://` from the NAS API is only playable on the same host as the server.
bool isServerLocalFileDirectPlayUrl(String? url) {
  final t = url?.trim().toLowerCase() ?? '';
  return t.startsWith('file://');
}

/// Whether [url] is a direct network play URL (`ssh://`, `smb://`, local `file://`).
bool isDirectNetworkPlayUrl(String? url) {
  final t = url?.trim().toLowerCase() ?? '';
  return t.startsWith('ssh://') ||
      t.startsWith('sftp://') ||
      t.startsWith('smb://') ||
      t.startsWith('file://');
}

/// libVLC SFTP: literal spaces in the path; embed `user:pass@` in the MRL when
/// [sshPassword] is set (required for dart_vlc — `--sftp-pwd` alone is unreliable,
/// and passwords containing `@` must be percent-encoded in the authority).
String directPlayUrlToVlcMrl(
  String directUrl, {
  String? sshUser,
  String? sshPassword,
}) {
  final t = directUrl.trim();
  if (t.isEmpty) return t;
  final lower = t.toLowerCase();
  if (lower.startsWith('sftp://')) {
    return _sftpMrlWithLiteralSpaces(
      t,
      sshUser: sshUser,
      sshPassword: sshPassword,
    );
  }
  if (lower.startsWith('ssh://')) {
    final rest = t.substring('ssh://'.length);
    final slash = rest.indexOf('/');
    final authority = slash < 0 ? rest : rest.substring(0, slash);
    final path = slash < 0 ? '/' : rest.substring(slash);
    var host = authority;
    if (host.startsWith('[') && host.contains(']')) {
      host = host.substring(1, host.indexOf(']'));
    }
    return _sftpMrl(host: host, path: path, user: sshUser, password: sshPassword);
  }
  return t;
}

String _sftpMrl({
  required String host,
  required String path,
  String? user,
  String? password,
}) {
  final p = path.isEmpty ? '/' : path;
  final u = (user ?? '').trim();
  final pass = (password ?? '').trim();
  if (u.isNotEmpty && pass.isNotEmpty) {
    final auth =
        '${Uri.encodeComponent(u)}:${Uri.encodeComponent(pass)}';
    return 'sftp://$auth@$host$p';
  }
  if (u.isNotEmpty) {
    return 'sftp://$u@$host$p';
  }
  return 'sftp://$host$p';
}

String _sftpMrlWithLiteralSpaces(
  String mrl, {
  String? sshUser,
  String? sshPassword,
}) {
  try {
    final u = Uri.parse(mrl);
    final host = u.host;
    var path = u.path;
    if (path.isEmpty) path = '/';
    path = path.replaceAll('%20', ' ');
    final userInfo = u.userInfo;
    if (userInfo.contains(':')) {
      final colon = userInfo.indexOf(':');
      final user = Uri.decodeComponent(userInfo.substring(0, colon));
      final pass = Uri.decodeComponent(userInfo.substring(colon + 1));
      return _sftpMrl(host: host, path: path, user: user, password: pass);
    }
    final user = userInfo.isNotEmpty
        ? Uri.decodeComponent(userInfo)
        : (sshUser ?? '').trim();
    final pass = (sshPassword ?? '').trim();
    if (user.isNotEmpty || pass.isNotEmpty) {
      return _sftpMrl(host: host, path: path, user: user, password: pass);
    }
    return _sftpMrl(host: host, path: path);
  } catch (_) {
    return mrl.replaceAll('%20', ' ');
  }
}
