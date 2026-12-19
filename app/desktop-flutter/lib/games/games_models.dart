class GameInstalledRow {
  const GameInstalledRow({
    required this.steamAppId,
    required this.name,
    required this.installDir,
    required this.installPath,
    required this.libraryFolder,
    this.stateFlags,
  });

  final String steamAppId;
  final String name;
  final String installDir;
  final String installPath;
  final String libraryFolder;
  final int? stateFlags;

  factory GameInstalledRow.fromJson(Map<String, dynamic> j) {
    return GameInstalledRow(
      steamAppId: '${j['steamAppId'] ?? j['appid'] ?? ''}',
      name: '${j['name'] ?? ''}',
      installDir: '${j['installDir'] ?? j['installdir'] ?? ''}',
      installPath: '${j['installPath'] ?? ''}',
      libraryFolder: '${j['libraryFolder'] ?? ''}',
      stateFlags: (j['stateFlags'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
        'steamAppId': steamAppId,
        'name': name,
        'installDir': installDir,
        'installPath': installPath,
        'libraryFolder': libraryFolder,
        if (stateFlags != null) 'stateFlags': stateFlags,
      };
}

class GameLibraryItem {
  const GameLibraryItem({
    required this.steamAppId,
    required this.name,
    required this.title,
    this.summary,
    this.genres = const [],
    this.releaseDate,
    this.platforms = const [],
    this.companies = const [],
    this.coverUrl,
    this.heroUrl,
    this.posterLocalKey,
    this.heroLocalKey,
    this.installPath = '',
    this.installDir = '',
    this.libraryFolder = '',
    this.favorite = false,
    this.playCount = 0,
    this.lastLaunchedAt,
    this.metadataSource,
  });

  final String steamAppId;
  final String name;
  final String title;
  final String? summary;
  final List<String> genres;
  final String? releaseDate;
  final List<String> platforms;
  final List<String> companies;
  final String? coverUrl;
  final String? heroUrl;
  final String? posterLocalKey;
  final String? heroLocalKey;
  final String installPath;
  final String installDir;
  final String libraryFolder;
  final bool favorite;
  final int playCount;
  final String? lastLaunchedAt;
  final String? metadataSource;

  factory GameLibraryItem.fromJson(Map<String, dynamic> j) {
    List<String> strList(dynamic v) {
      if (v is! List) return const [];
      return v.map((e) => '$e').where((s) => s.isNotEmpty).toList();
    }

    return GameLibraryItem(
      steamAppId: '${j['steamAppId'] ?? ''}',
      name: '${j['name'] ?? ''}',
      title: '${j['title'] ?? j['name'] ?? ''}',
      summary: j['summary'] as String?,
      genres: strList(j['genres']),
      releaseDate: j['releaseDate'] as String?,
      platforms: strList(j['platforms']),
      companies: strList(j['companies']),
      coverUrl: j['coverUrl'] as String?,
      heroUrl: j['heroUrl'] as String?,
      posterLocalKey: j['posterLocalKey'] as String?,
      heroLocalKey: j['heroLocalKey'] as String?,
      installPath: '${j['installPath'] ?? ''}',
      installDir: '${j['installDir'] ?? ''}',
      libraryFolder: '${j['libraryFolder'] ?? ''}',
      favorite: j['favorite'] == true,
      playCount: (j['playCount'] as num?)?.toInt() ?? 0,
      lastLaunchedAt: j['lastLaunchedAt'] as String?,
      metadataSource: j['metadataSource'] as String?,
    );
  }

  Map<String, dynamic> toJsonMap() => {
        'steamAppId': steamAppId,
        'name': name,
        'title': title,
        if (summary != null) 'summary': summary,
        'genres': genres,
        if (releaseDate != null) 'releaseDate': releaseDate,
        'platforms': platforms,
        'companies': companies,
        if (coverUrl != null) 'coverUrl': coverUrl,
        if (coverUrl != null) 'posterUrl': coverUrl,
        if (heroUrl != null) 'heroUrl': heroUrl,
        if (posterLocalKey != null) 'posterLocalKey': posterLocalKey,
        if (heroLocalKey != null) 'heroLocalKey': heroLocalKey,
        'installPath': installPath,
        'installDir': installDir,
        'libraryFolder': libraryFolder,
        'favorite': favorite,
        'playCount': playCount,
        if (lastLaunchedAt != null) 'lastLaunchedAt': lastLaunchedAt,
        if (metadataSource != null) 'metadataSource': metadataSource,
      };
}
