#!/usr/bin/env python3
"""Rename SMB-prefixed files and symbols to library-oriented names.
Preserves: /api/library/ URLs, smb:// protocol, server JSON fields, SMB_* env vars.
"""
import os
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FLUTTER = ROOT / "desktop-flutter"

FILE_RENAMES = {
    "lib/api/smb_catalog_sse_client.dart": "lib/api/catalog_sse_client.dart",
    "lib/catalog/smb_catalog_sync.dart": "lib/catalog/catalog_sync.dart",
    "lib/catalog/smb_file_rename_dialog.dart": "lib/catalog/file_rename_dialog.dart",
    "lib/catalog/smb_metadata_rematch_dialog.dart": "lib/catalog/metadata_rematch_dialog.dart",
    "lib/catalog/smb_playback_remux.dart": "lib/catalog/playback_remux.dart",
    "lib/playback/player_smb_vlc_pane.dart": "lib/playback/player_vlc_pane.dart",
    "lib/playback/smb_binge_up_next_overlay.dart": "lib/playback/binge_up_next_overlay.dart",
    "lib/playback/smb_open_inapp_playback.dart": "lib/playback/open_inapp_playback.dart",
    "lib/playback/smb_playback_dock.dart": "lib/playback/playback_dock.dart",
    "lib/playback/smb_playback_route.dart": "lib/playback/playback_route.dart",
    "lib/playback/smb_playback_route_tracker.dart": "lib/playback/playback_route_tracker.dart",
    "lib/playback/smb_playback_tv_nav.dart": "lib/playback/playback_tv_nav.dart",
    "lib/playback/smb_player_navigation.dart": "lib/playback/player_navigation.dart",
    "lib/playback/smb_transport_bar.dart": "lib/playback/transport_bar.dart",
    "lib/playback/smb_tv_external_playlist.dart": "lib/playback/tv_external_playlist.dart",
    "lib/playback/smb_tv_next_episode.dart": "lib/playback/tv_next_episode.dart",
    "lib/screens/player_smb_screen.dart": "lib/screens/library_player_screen.dart",
    "lib/screens/smb_catalog_detail_screen.dart": "lib/screens/catalog_detail_screen.dart",
    "lib/screens/smb_library_home_screen.dart": "lib/screens/library_home_screen.dart",
    "lib/screens/smb_music_artist_screen.dart": "lib/screens/music_artist_screen.dart",
    "lib/screens/smb_tv_browse_screen.dart": "lib/screens/tv_browse_screen.dart",
    "lib/smb/smb_direct_play_url.dart": "lib/library/direct_play_url.dart",
    "lib/smb/smb_library_root.dart": "lib/library/library_root.dart",
    "lib/smb/ssh_direct_play_url.dart": "lib/library/ssh_direct_play_url.dart",
    "lib/storage/smb_catalog_local_store.dart": "lib/storage/catalog_local_store.dart",
    "lib/storage/smb_detail_bundle_cache.dart": "lib/storage/detail_bundle_cache.dart",
    "lib/storage/smb_direct_play_resolver.dart": "lib/storage/direct_play_resolver.dart",
    "lib/storage/smb_roots_local_store.dart": "lib/storage/library_roots_local_store.dart",
    "test/smb_catalog_local_store_test.dart": "test/catalog_local_store_test.dart",
    "test/smb_direct_play_url_test.dart": "test/direct_play_url_test.dart",
    "test/smb_tv_next_episode_test.dart": "test/tv_next_episode_test.dart",
}

# Import path fragments after file moves
IMPORT_REPLACEMENTS = [
    ("smb_catalog_sse_client.dart", "catalog_sse_client.dart"),
    ("smb_catalog_sync.dart", "catalog_sync.dart"),
    ("smb_file_rename_dialog.dart", "file_rename_dialog.dart"),
    ("smb_metadata_rematch_dialog.dart", "metadata_rematch_dialog.dart"),
    ("smb_playback_remux.dart", "playback_remux.dart"),
    ("player_smb_vlc_pane.dart", "player_vlc_pane.dart"),
    ("smb_binge_up_next_overlay.dart", "binge_up_next_overlay.dart"),
    ("smb_open_inapp_playback.dart", "open_inapp_playback.dart"),
    ("smb_playback_dock.dart", "playback_dock.dart"),
    ("smb_playback_route.dart", "playback_route.dart"),
    ("smb_playback_route_tracker.dart", "playback_route_tracker.dart"),
    ("smb_playback_tv_nav.dart", "playback_tv_nav.dart"),
    ("smb_player_navigation.dart", "player_navigation.dart"),
    ("smb_transport_bar.dart", "transport_bar.dart"),
    ("smb_tv_external_playlist.dart", "tv_external_playlist.dart"),
    ("smb_tv_next_episode.dart", "tv_next_episode.dart"),
    ("player_smb_screen.dart", "library_player_screen.dart"),
    ("smb_catalog_detail_screen.dart", "catalog_detail_screen.dart"),
    ("smb_library_home_screen.dart", "library_home_screen.dart"),
    ("smb_music_artist_screen.dart", "music_artist_screen.dart"),
    ("smb_tv_browse_screen.dart", "tv_browse_screen.dart"),
    ("smb_direct_play_url.dart", "direct_play_url.dart"),
    ("smb_library_root.dart", "library_root.dart"),
    ("smb_catalog_local_store.dart", "catalog_local_store.dart"),
    ("smb_detail_bundle_cache.dart", "detail_bundle_cache.dart"),
    ("smb_direct_play_resolver.dart", "direct_play_resolver.dart"),
    ("smb_roots_local_store.dart", "library_roots_local_store.dart"),
    ("../smb/", "../library/"),
    ("package:homecinema_desktop/smb/", "package:homecinema_desktop/library/"),
]

# Symbol replacements: (old, new) — order matters (longer/specific first)
SYMBOL_REPLACEMENTS = [
    ("SmbMusicArtistScreen", "MusicArtistScreen"),
    ("SmbCatalogDetailScreen", "CatalogDetailScreen"),
    ("SmbLibraryHomeScreen", "LibraryHomeScreen"),
    ("SmbTvShowHubScreen", "TvShowHubScreen"),
    ("SmbMovieCollectionScreen", "MovieCollectionScreen"),
    ("SmbCatalogParseResult", "CatalogParseResult"),
    ("SmbCatalogLocalStore", "CatalogLocalStore"),
    ("SmbDetailBundleCache", "DetailBundleCache"),
    ("SmbDirectPlayResolver", "DirectPlayResolver"),
    ("SmbRootsLocalStore", "LibraryRootsLocalStore"),
    ("SmbLibraryRootEntry", "LibraryRootEntry"),
    ("SmbPlaybackDockSnapshot", "PlaybackDockSnapshot"),
    ("SmbPlaybackDockOverlayHost", "PlaybackDockOverlayHost"),
    ("SmbPlaybackDockHost", "PlaybackDockHost"),
    ("SmbPlaybackRouteTracker", "PlaybackRouteTracker"),
    ("SmbPlayerBreadcrumbNav", "PlayerBreadcrumbNav"),
    ("SmbBingeUpNextOverlay", "BingeUpNextOverlay"),
    ("SmbTransportBar", "TransportBar"),
    ("PlayerSmbVlcPane", "PlayerVlcPane"),
    ("PlayerSmbScreen", "LibraryPlayerScreen"),
    ("_SmbMetadataRematchDialog", "_MetadataRematchDialog"),
    ("_SmbLibraryGate", "_LibraryGate"),
    ("SmbTarget", "DirectPlayTarget"),
    ("SmbCatalogSseClient", "CatalogSseClient"),
    ("openSmbMetadataRematchFlow", "openMetadataRematchFlow"),
    ("openSmbRenameFileDialog", "openRenameFileDialog"),
    ("openHomeCinemaSmbPlayback", "openHomeCinemaPlayback"),
    ("tryOpenSmbLibraryFileInStandaloneVlc", "tryOpenLibraryFileInStandaloneVlc"),
    ("tryOpenSmbLibraryFileInTrackedVlc", "tryOpenLibraryFileInTrackedVlc"),
    ("openSmbLibraryFileInExternalVlcFromContext", "openLibraryFileInExternalVlcFromContext"),
    ("_evictExistingSmbPlayerRoutes", "_evictExistingLibraryPlayerRoutes"),
    ("invalidateSmbMusicArtistMeta", "invalidateMusicArtistMeta"),
    ("smbArtistMetaHasPortrait", "artistMetaHasPortrait"),
    ("smbNormalizeCatalogRelPath", "normalizeCatalogRelPath"),
    ("smbCatalogRowByPath", "catalogRowByPath"),
    ("smbCatalogCoerceRoot", "catalogCoerceRoot"),
    ("smbCatalogBasename", "catalogBasename"),
    ("smbRematchUserFacingApiError", "rematchUserFacingApiError"),
    ("parseSmbCatalogPayload", "parseCatalogPayload"),
    ("smbRelativePathLooksLikeTvEpisode", "relativePathLooksLikeTvEpisode"),
    ("smbGuessNextEpisodeRelativePath", "guessNextEpisodeRelativePath"),
    ("smbPlaybackPrefersRemux", "playbackPrefersRemux"),
    ("smbPlaybackRemuxServerEligible", "playbackRemuxServerEligible"),
    ("smbPlaybackDockClear", "playbackDockClear"),
    ("smbDirectPlayUrlFromRoots", "directPlayUrlFromRoots"),
    ("smbTargetToDirectPlayUrl", "targetToDirectPlayUrl"),
    ("parseSmbLibraryUrl", "parseLegacySmbLibraryUrl"),
    ("homecinemaVlcSmbCredentialArgv", "homecinemaVlcCredentialArgv"),
    ("kSmbPlayerRouteName", "kLibraryPlayerRouteName"),
    ("smbPlaybackRouteTracker", "playbackRouteTracker"),
    ("smbPlaybackDock", "playbackDock"),
    ("smbItemDetailBundle", "libraryItemDetailBundle"),
    ("smbDeleteLibraryFile", "deleteLibraryFile"),
    ("smbSubdlSubtitleSearch", "subdlSubtitleSearch"),
    ("smbSubdlSubtitleDownload", "subdlSubtitleDownload"),
    ("smbSubdlSubtitleTryLocal", "subdlSubtitleTryLocal"),
    ("smbMetadataAutoResolve", "libraryMetadataAutoResolve"),
    ("smbMetadataApplyAsync", "libraryMetadataApplyAsync"),
    ("smbMetadataApplyStatus", "libraryMetadataApplyStatus"),
    ("smbMetadataApply", "libraryMetadataApply"),
    ("smbMetadataCandidates", "libraryMetadataCandidates"),
    ("smbMetadataSearchQuick", "libraryMetadataSearchQuick"),
    ("smbMusicArtistProfileApply", "libraryMusicArtistProfileApply"),
    ("smbMusicArtistProfilesRefreshAsync", "libraryMusicArtistProfilesRefreshAsync"),
    ("smbMusicScanAsync", "libraryMusicScanAsync"),
    ("smbMusicArtistMetaPrefetch", "libraryMusicArtistMetaPrefetch"),
    ("smbMusicArtistMeta", "libraryMusicArtistMeta"),
    ("smbTvSeasonPlaylistM3u", "tvSeasonPlaylistM3u"),
    ("smbTvSeasonPlaylistUri", "tvSeasonPlaylistUri"),
    ("smbTvSeasonInfo", "tvSeasonInfo"),
    ("smbCatalogBackgroundPauseSet", "libraryCatalogBackgroundPauseSet"),
    ("smbCatalogBackgroundPauseGet", "libraryCatalogBackgroundPauseGet"),
    ("smbCatalogStaleMetadataRefreshEnqueue", "libraryCatalogStaleMetadataRefreshEnqueue"),
    ("smbCatalogMetadataRefreshForCategoryAsync", "libraryCatalogMetadataRefreshForCategoryAsync"),
    ("smbCatalogMetadataRefreshForCategory", "libraryCatalogMetadataRefreshForCategory"),
    ("smbCatalogChangesSince", "libraryCatalogChangesSince"),
    ("smbCatalogDeltaSince", "libraryCatalogDeltaSince"),
    ("smbCatalogPage", "libraryCatalogPage"),
    ("smbCatalogEventsUri", "libraryCatalogEventsUri"),
    ("smbCatalogStatus", "libraryCatalogStatus"),
    ("smbCatalogCancel", "libraryCatalogCancel"),
    ("smbCatalogIncremental", "libraryCatalogIncremental"),
    ("smbCatalogMeta", "libraryCatalogMeta"),
    ("smbCatalog", "libraryCatalog"),
    ("smbDirectPlaybackUrl", "libraryDirectPlaybackUrl"),
    ("smbFilePlaybackUrl", "libraryFilePlaybackUrl"),
    ("smbFileUri", "libraryFileUri"),
    ("smbBrowse", "libraryBrowse"),
    ("smbMetadata", "libraryMetadata"),
    ("smbPlaybackProgressList", "libraryPlaybackProgressList"),
    ("smbPlaybackProgressGetOne", "libraryPlaybackProgressGetOne"),
    ("smbPlaybackProgressUpsert", "libraryPlaybackProgressUpsert"),
    ("smbPlaybackProgressDelete", "libraryPlaybackProgressDelete"),
    ("smbPlaybackProgressPlexImport", "libraryPlaybackProgressPlexImport"),
    ("smbPlaybackProgressClear", "libraryPlaybackProgressClear"),
    ("smbPlaybackProgressDelete", "libraryPlaybackProgressDelete"),
    ("smbPlaybackProgressPut", "libraryPlaybackProgressPut"),
    ("smbPlaybackProgressGetOne", "libraryPlaybackProgressGetOne"),
    ("smbPlaybackProgressList", "libraryPlaybackProgressList"),
    ("smbRenameLibraryFile", "renameLibraryFile"),
    ("smbPinMusicVideoPaths", "pinMusicVideoPaths"),
    ("invalidateSmbMusicArtistMeta", "invalidateMusicArtistMeta"),
    ("verifySmbFilePlayback", "verifyLibraryFilePlayback"),
    ("smb_catalog_", "library_catalog_"),
    ("smb_roots_", "library_roots_"),
    ("smb_detail_bundle_", "detail_bundle_"),
    ("smbRootId", "libraryRootId"),
    ("metaSmbDirectPlayUrl", "metaDirectPlayUrl"),
    ("_smbRematchApplyPick", "_rematchApplyPick"),
    ("_smbEnabled", "_libraryEnabled"),
]

# User-facing / comment string replacements (not API paths)
TEXT_REPLACEMENTS = [
    ("SMB library is not enabled on the server.", "Media library is not enabled on the server."),
    (
        "Set SMB_USERNAME / SMB_PASSWORD and at least one smb:// location: "
        "use MEDIA_PATH_MAP_JSON / MOVIES / TV / MUSIC, or SMB_LIBRARY_ROOTS (JSON array), or "
        "SMB_LIBRARY_URL in `.env` at the repo root. Restart the server, then Retry.",
        "Set LIBRARY_SSH_USER / LIBRARY_SSH_PASSWORD and library paths in `.env` "
        "(MEDIA_PATH_MAP_JSON / MOVIES / TV / MUSIC, or LIBRARY_ROOTS). Restart the server, then Retry.",
    ),
    ("from the SMB share?", "from the server?"),
    ("from the SMB share?\n", "from the server?\n"),
    ("your SMB movie catalog yet.", "your movie catalog yet."),
    ("Opened in VLC (SMB).", "Opened in VLC."),
    ("Could not open VLC or get smb:// URL. Check server, PATH, and SMB env.",
     "Could not open VLC or get play URL. Check server, PATH, and library credentials."),
    (
        "Could not open VLC or get smb:// URL. Check server, PATH, and "
        "HOMECINEMA_VLC_SMB_* / .env credentials.",
        "Could not open VLC or get play URL. Check server, PATH, and "
        "LIBRARY_SSH_* / .env credentials.",
    ),
    ("LAN · SMB", "LAN · library"),
    ("Pause automatic SMB scans on the server", "Pause automatic library scans on the server"),
    ("Resume automatic SMB scans on the server", "Resume automatic library scans on the server"),
    (
        "Background SMB scans and metadata refresh are paused on the server. ",
        "Background library scans and metadata refresh are paused on the server. ",
    ),
    ("First run scans all SMB folders and may take several minutes.",
     "First run scans all library folders and may take several minutes."),
    ("SMB paths grouped by catalog root", "Library paths grouped by catalog root"),
    ("SMB playback uses the Home Cinema API", "Playback uses the Home Cinema API"),
    ("Server cannot read this file via SMB.", "Server cannot read this file."),
    ("Browse once while the server is online to cache SMB roots,",
     "Browse once while the server is online to cache library roots,"),
    ("or check HOMECINEMA_VLC_SMB_* / .env.", "or check LIBRARY_SSH_* / .env."),
    ("discover · scanning SMB library for music video files…",
     "discover · scanning library for music video files…"),
    ("per-folder paths checked across SMB roots", "per-folder paths checked across library roots"),
    ("Incremental SMB scan after in-app rename", "Incremental library scan after in-app rename"),
    ("Check SMB paths and scan warnings.", "Check library paths and scan warnings."),
    ("(set HOMECINEMA_VLC_SMB_* from .env).", "(set LIBRARY_SSH_* from .env)."),
    ("Gate could not confirm SMB on the server", "Gate could not confirm library on the server"),
    ("starve SMB + HTTP while video", "starve library HTTP while video"),
    ("pause server timer SMB walks", "pause server timer library walks"),
    ("SMB files appear without waiting", "New library files appear without waiting"),
    ("Server-side pause for timer SMB scans", "Server-side pause for timer library scans"),
    ("Same logical movie on one SMB root", "Same logical movie on one library root"),
    ("Pause server background SMB/metadata timers", "Pause server background library/metadata timers"),
    ("(SMB, TMDB/TVDB, large catalogs)", "(library server, TMDB/TVDB, large catalogs)"),
    ("one sample file on SMB, but series search", "one sample file on the server, but series search"),
    ("reads this file path from SMB for context.", "reads this file path from the server for context."),
    ("Renames the underlying file on the SMB share", "Renames the underlying file on the server"),
    ("incremental SMB catalog reconcile", "incremental library catalog reconcile"),
    ("Poster grid for deduped SMB movie rows", "Poster grid for deduped movie rows"),
    ("catalog-style SMB paths", "catalog-style library paths"),
    ("from SMB player breadcrumbs", "from player breadcrumbs"),
    ("above the SMB player", "above the library player"),
    ("Opens SMB library playback", "Opens library playback"),
    ("for the footer mini-player (set from [PlayerSmbScreen]",
     "for the footer mini-player (set from [LibraryPlayerScreen]"),
    ("when the SMB player route is covered", "when the library player route is covered"),
    ("SMB library root for `playlist.m3u`", "Library root for `playlist.m3u`"),
    ("Catalog row matches this playback target — safe to skip extra SMB probe calls.",
     "Catalog row matches this playback target — safe to skip extra file probe calls."),
    ("API cache may omit (cast, air date) before SMB verify / enrichment.",
     "API cache may omit (cast, air date) before file verify / enrichment."),
    ("HTTP→SMB can need a long time", "HTTP streaming can need a long time"),
    ("media_kit sets libmpv `network-timeout`", "media_kit sets libmpv `network-timeout`"),
    ("SMB + poster API stay ahead", "poster API stay ahead"),
    ("heavy SMB + catalog load", "heavy catalog load"),
    ("Created .env from deploy/.env.client.example — set HOMECINEMA_BASE_URL and SMB creds.",
     "Created .env from deploy/.env.client.example — set HOMECINEMA_BASE_URL and library creds."),
]

SCAN_EXTENSIONS = {".dart", ".md", ".sh", ".example", ".json", ".yaml", ".yml", ".ts", ".tsx", ".js"}
SCAN_DIRS = [
    ROOT / "desktop-flutter",
    ROOT / "docs",
    ROOT / "scripts",
    ROOT / "deploy",
    ROOT / ".cursor",
]


def git_mv(src: Path, dst: Path) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["git", "mv", str(src), str(dst)], check=True)


def rename_files() -> None:
    os.chdir(FLUTTER)
    # Create lib/library and move files
    (FLUTTER / "lib/library").mkdir(parents=True, exist_ok=True)
    for old_rel, new_rel in FILE_RENAMES.items():
        src = FLUTTER / old_rel
        dst = FLUTTER / new_rel
        if src.exists():
            git_mv(src, dst)
    # Remove empty lib/smb if possible
    smb_dir = FLUTTER / "lib/smb"
    if smb_dir.exists() and not any(smb_dir.iterdir()):
        smb_dir.rmdir()


def apply_replacements(content: str) -> str:
    for old, new in SYMBOL_REPLACEMENTS:
        content = content.replace(old, new)
    for old, new in IMPORT_REPLACEMENTS:
        content = content.replace(old, new)
    for old, new in TEXT_REPLACEMENTS:
        content = content.replace(old, new)
    return content


def process_files() -> None:
    for base in SCAN_DIRS:
        if not base.exists():
            continue
        for path in base.rglob("*"):
            if not path.is_file():
                continue
            if path.suffix not in SCAN_EXTENSIONS and path.name not in {"homecinema-app"}:
                continue
            if "rename-smb-to-library.py" in str(path):
                continue
            if "vlc_log" in str(path):
                continue
            try:
                text = path.read_text(encoding="utf-8")
            except (UnicodeDecodeError, OSError):
                continue
            new_text = apply_replacements(text)
            if new_text != text:
                path.write_text(new_text, encoding="utf-8")


def main() -> None:
    rename_files()
    process_files()
    print("Done: file renames + symbol/text replacements.")


if __name__ == "__main__":
    main()
