/// Library root parsing — mirrors server library-root config.
library;

class LibraryRoot {
  const LibraryRoot({
    required this.host,
    required this.share,
    required this.basePath,
  });

  final String host;
  final String share;

  /// Directory within the share (leading slash, no trailing slash).
  final String basePath;
}

/// One configured library root from `GET /api/library/roots`.
class LibraryRootEntry {
  const LibraryRootEntry({
    required this.id,
    required this.label,
    required this.url,
    this.effectiveBasePath,
    this.backend,
    this.localBasePath,
    this.remoteBasePath,
  });

  final int id;
  final String label;
  final String url;

  /// `smb` | `local` | `ssh` from server roots API.
  final String? backend;

  /// Absolute path on NAS (`local` backend) or SSH host (`ssh` backend).
  final String? localBasePath;
  final String? remoteBasePath;

  /// NAS-resolved folder names when the server has walked this root.
  final String? effectiveBasePath;

  /// POSIX base path for ssh direct-play URL building.
  String? get absoluteBasePath {
    final local = localBasePath?.trim();
    if (local != null && local.isNotEmpty) return local;
    final remote = remoteBasePath?.trim();
    if (remote != null && remote.isNotEmpty) return remote;
    final u = url.trim();
    if (u.toLowerCase().startsWith('file://')) {
      try {
        return Uri.parse(u).path;
      } catch (_) {}
    }
    if (u.toLowerCase().startsWith('ssh://')) {
      try {
        return Uri.parse(u).path;
      } catch (_) {}
    }
    return null;
  }

  LibraryRoot toLibraryRoot() {
    final parsed = parseLegacySmbLibraryUrl(url);
    final eff = effectiveBasePath?.trim();
    if (eff != null && eff.isNotEmpty) {
      return LibraryRoot(
        host: parsed.host,
        share: parsed.share,
        basePath: eff.startsWith('/') ? eff : '/$eff',
      );
    }
    return parsed;
  }

  factory LibraryRootEntry.fromJson(Map<String, dynamic> j) {
    final idRaw = j['id'];
    final id = idRaw is int
        ? idRaw
        : idRaw is num
            ? idRaw.toInt()
            : int.tryParse('$idRaw') ?? 0;
    return LibraryRootEntry(
      id: id,
      label: '${j['label'] ?? ''}',
      url: '${j['url'] ?? ''}'.trim(),
      backend: j['backend'] is String ? (j['backend'] as String).trim() : null,
      localBasePath: j['localBasePath'] is String
          ? (j['localBasePath'] as String).trim()
          : null,
      remoteBasePath: j['remoteBasePath'] is String
          ? (j['remoteBasePath'] as String).trim()
          : null,
      effectiveBasePath: j['effectiveBasePath'] is String
          ? (j['effectiveBasePath'] as String).trim()
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'url': url,
        if (backend != null && backend!.isNotEmpty) 'backend': backend,
        if (localBasePath != null && localBasePath!.isNotEmpty)
          'localBasePath': localBasePath,
        if (remoteBasePath != null && remoteBasePath!.isNotEmpty)
          'remoteBasePath': remoteBasePath,
        if (effectiveBasePath != null && effectiveBasePath!.isNotEmpty)
          'effectiveBasePath': effectiveBasePath,
      };
}

/// Parse e.g. `smb://nas/Share/Movies`.
LibraryRoot parseLegacySmbLibraryUrl(String url) {
  final trimmed = url.trim();
  final u = Uri.parse(trimmed);
  if (u.scheme != 'smb') {
    throw FormatException('Media library URL must use smb:// scheme');
  }
  final host = u.host;
  if (host.isEmpty) {
    throw FormatException('Media library URL needs a hostname');
  }
  final parts = u.pathSegments.where((s) => s.isNotEmpty).map((seg) {
    try {
      return Uri.decodeComponent(seg);
    } catch (_) {
      return seg;
    }
  }).toList();
  if (parts.isEmpty) {
    throw FormatException(
      'Media library URL must include a share name, e.g. smb://nas/ShareName',
    );
  }
  final share = parts.first;
  final rest = parts.skip(1).toList();
  final basePath = rest.isEmpty ? '' : '/${rest.join('/')}';
  return LibraryRoot(host: host, share: share, basePath: basePath);
}

String safeRelativeLibraryPath(String rel) {
  final segments = rel.split(RegExp(r'[/\\]+')).where((s) => s.isNotEmpty);
  for (final s in segments) {
    if (s == '.') throw FormatException('Invalid path: .');
  }
  final list = segments.toList();
  return list.isEmpty ? '' : '/${list.join('/')}';
}

String libraryShareGuardPrefix(String basePath) {
  final n = _posixNormalize(
    (basePath.isEmpty ? '/' : basePath).replaceAll(RegExp(r'/+$'), ''),
  );
  final segs = n.split('/').where((s) => s.isNotEmpty).toList();
  if (segs.length >= 2) return '/${segs.first}';
  return '/';
}

void _assertResolvedPathUnderShareGuard(String basePath, String resolvedAbs) {
  final guard = libraryShareGuardPrefix(basePath);
  if (guard == '/') return;
  if (resolvedAbs != guard && !resolvedAbs.startsWith('$guard/')) {
    throw FormatException('Invalid path: resolves outside configured share prefix');
  }
}

String posixJoinWithinShare(String basePath, String rel) {
  final b = basePath.replaceAll(RegExp(r'/+$'), '');
  final r = rel.replaceAll(RegExp(r'^/+'), '');
  if (b.isEmpty && r.isEmpty) return '/';
  if (b.isEmpty) return '/$r';
  if (r.isEmpty) return b.startsWith('/') ? b : '/$b';
  final joined = '${b.startsWith('/') ? b : '/$b'}/$r';
  return joined.replaceAll(RegExp(r'/+'), '/');
}

String _posixNormalize(String p) {
  final segs = <String>[];
  for (final part in p.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (segs.isNotEmpty) segs.removeLast();
      continue;
    }
    segs.add(part);
  }
  return segs.isEmpty ? '/' : '/${segs.join('/')}';
}

/// Target file on the NAS for [root] + catalog-relative [rel].
DirectPlayTarget libraryPathToTarget(LibraryRoot root, String rel) {
  final safe = safeRelativeLibraryPath(rel);
  final suffix = safe.startsWith('/') ? safe.substring(1) : safe;
  final joined = posixJoinWithinShare(root.basePath, suffix);
  final p = _posixNormalize(joined);
  _assertResolvedPathUnderShareGuard(root.basePath, p);
  return DirectPlayTarget(host: root.host, share: root.share, path: p);
}

class DirectPlayTarget {
  const DirectPlayTarget({
    required this.host,
    required this.share,
    required this.path,
  });

  final String host;
  final String share;
  final String path;
}
