#!/usr/bin/env python3
"""Rename server smb-* modules to library-* and apply symbol/import renames."""
from __future__ import annotations

import re
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SERVER = ROOT / "server"
SRC = SERVER / "src"

FILE_RENAMES = {
    "library-smb-routes.ts": "library-routes.ts",
    "smb-delete-file.ts": "library-delete-file.ts",
    "smb-delete-file.test.ts": "library-delete-file.test.ts",
    "smb-catalog.ts": "library-catalog.ts",
    "smb-path-disk-sync.ts": "library-path-disk-sync.ts",
    "smb-metadata-override.ts": "library-metadata-override.ts",
    "smb-catalog-apply-response.ts": "library-catalog-apply-response.ts",
    "smb-metadata-apply-job.ts": "library-metadata-apply-job.ts",
    "smb-rename-file.ts": "library-rename-file.ts",
    "smb-range-response.ts": "library-range-response.ts",
    "smb-playlist-m3u.ts": "library-playlist-m3u.ts",
    "smb-music-video-silo-move.ts": "library-music-video-silo-move.ts",
    "smb-music-video-silo-move.test.ts": "library-music-video-silo-move.test.ts",
    "smb-music-video-env.ts": "library-music-video-env.ts",
    "smb-music-video-env.test.ts": "library-music-video-env.test.ts",
    "smb-mrl.ts": "library-direct-play-url.ts",
    "smb-mrl.test.ts": "library-direct-play-url.test.ts",
    "smb-metadata-resolve.ts": "library-metadata-resolve.ts",
    "smb-metadata-flush.ts": "library-metadata-flush.ts",
    "smb-metadata-flush.test.ts": "library-metadata-flush.test.ts",
    "smb-library-config.ts": "library-config.ts",
    "smb-library-config.test.ts": "library-config.test.ts",
    "smb-item-detail-bundle.ts": "library-item-detail-bundle.ts",
    "smb-internal-file-url.ts": "library-internal-file-url.ts",
    "smb-external-rename.ts": "library-external-rename.ts",
    "smb-entry-path.ts": "library-entry-path.ts",
    "smb-catalog-path.ts": "library-catalog-path.ts",
    "smb-catalog-tv-incomplete.test.ts": "library-catalog-tv-incomplete.test.ts",
    "smb-catalog-patch.test.ts": "library-catalog-patch.test.ts",
}

DELETE_FILES = [
    "smb.ts",
    "smb-library-root.ts",
    "smb-resolve-base-path.ts",
    "smb-resolve-base-path.test.ts",
    "smb-resolved-base-cache.ts",
    "smb-credential-normalize.ts",
]

SYMBOL_REPLACEMENTS = [
    ("registerSmbLibraryRoutes", "registerLibraryRoutes"),
    ("deleteSmbLibraryMediaFile", "deleteLibraryMediaFile"),
    ("renameSmbLibraryMediaFile", "renameLibraryMediaFile"),
    ("normalizeSmbCatalogRelPath", "normalizeLibraryCatalogRelPath"),
    ("smbMetadataCacheKey", "libraryMetadataCacheKey"),
    ("reconcileSmbCatalog", "reconcileLibraryCatalog"),
    ("primeSmbLibraryPathCacheIfNeeded", "primeLibraryPathCacheIfNeeded"),
    ("refreshStaleCatalogMetadata", "refreshStaleCatalogMetadata"),
    ("smbDiscoveryPreview", "libraryDiscoveryPreview"),
    ("buildSmbItemDetailBundle", "buildLibraryItemDetailBundle"),
    ("buildSmbFileMetadata", "buildLibraryFileMetadata"),
    ("buildSmbInternalFileUrl", "buildLibraryInternalFileUrl"),
    ("pinSmbPathsAsMusicVideo", "pinLibraryPathsAsMusicVideo"),
    ("probeMediaStreamsForSmbFile", "probeMediaStreamsForLibraryFile"),
    ("loadSmbLibraryRoots", "loadLibraryRoots"),
    ("SmbLibraryRootEntry", "LibraryRootEntry"),
    ("libraryRootIsSmb", "libraryRootIsLegacySmb"),
    ("smbTargetToDirectPlayUrl", "legacySmbTargetToDirectPlayUrl"),
    ("normalizeSmbEntryDisplayName", "normalizeLibraryEntryDisplayName"),
    ("SmbDirEntry", "LibraryDirEntry"),
    ("SmbRange", "LibraryByteRange"),
    ("smbDirectPlayUrl", "directPlayUrl"),
    ("smbLibrary", "library"),
    ("smbAuth", "libraryAuth"),
    ("smbLibEnabled", "libraryEnabled"),
    ("smbLibraryDisabled", "libraryDisabled"),
    ("smb_delete_failed", "storage_delete_failed"),
    ("SMB catalog", "Library catalog"),
    ("SMB library", "Media library"),
    ("SMB scan", "Library scan"),
    ("SMB metadata", "Library metadata"),
    ("SMB path cache", "Library path cache"),
    ("SMB-only", "legacy"),
]

IMPORT_REPLACEMENTS = [
    ("./smb-delete-file.js", "./library-delete-file.js"),
    ("./smb-catalog.js", "./library-catalog.js"),
    ("./smb-path-disk-sync.js", "./library-path-disk-sync.js"),
    ("./smb-metadata-override.js", "./library-metadata-override.js"),
    ("./smb-catalog-apply-response.js", "./library-catalog-apply-response.js"),
    ("./smb-metadata-apply-job.js", "./library-metadata-apply-job.js"),
    ("./smb-rename-file.js", "./library-rename-file.js"),
    ("./smb-range-response.js", "./library-range-response.js"),
    ("./smb-playlist-m3u.js", "./library-playlist-m3u.js"),
    ("./smb-music-video-silo-move.js", "./library-music-video-silo-move.js"),
    ("./smb-music-video-env.js", "./library-music-video-env.js"),
    ("./smb-mrl.js", "./library-direct-play-url.js"),
    ("./smb-metadata-resolve.js", "./library-metadata-resolve.js"),
    ("./smb-metadata-flush.js", "./library-metadata-flush.js"),
    ("./smb-library-config.js", "./library-config.js"),
    ("./smb-item-detail-bundle.js", "./library-item-detail-bundle.js"),
    ("./smb-internal-file-url.js", "./library-internal-file-url.js"),
    ("./smb-external-rename.js", "./library-external-rename.js"),
    ("./smb-entry-path.js", "./library-entry-path.js"),
    ("./smb-catalog-path.js", "./library-catalog-path.js"),
    ("./library-smb-routes.js", "./library-routes.js"),
    ("./smb-library-root.js", "./library-path-utils.js"),
    ("./smb-resolved-base-cache.js", "./library-path-utils.js"),
    ("./smb-resolve-base-path.js", "./library-path-utils.js"),
    ("./smb.js", "./library-storage-types.js"),
    ("./smb-credential-normalize.js", "./library-env.js"),
]

SCAN_DIRS = [SRC, ROOT / "scripts", ROOT / "deploy", ROOT / "docs", ROOT / "desktop-flutter"]


def git_mv(src: Path, dst: Path) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    try:
        subprocess.run(["git", "mv", str(src), str(dst)], check=True, cwd=ROOT)
    except subprocess.CalledProcessError:
        shutil.move(str(src), str(dst))


def rename_files() -> None:
    for old_name, new_name in FILE_RENAMES.items():
        src = SRC / old_name
        dst = SRC / new_name
        if src.exists():
            git_mv(src, dst)


def apply_text(content: str) -> str:
    for old, new in SYMBOL_REPLACEMENTS:
        content = content.replace(old, new)
    for old, new in IMPORT_REPLACEMENTS:
        content = content.replace(old, new)
    return content


def process_tree() -> None:
    exts = {".ts", ".tsx", ".js", ".md", ".sh", ".example", ".dart", ".json", ".yaml", ".yml"}
    for base in SCAN_DIRS:
        if not base.exists():
            continue
        for path in base.rglob("*"):
            if not path.is_file():
                continue
            if path.suffix not in exts and path.name not in {".env", "homecinema-app"}:
                continue
            if "server-de-smb-refactor.py" in str(path):
                continue
            try:
                text = path.read_text(encoding="utf-8")
            except (UnicodeDecodeError, OSError):
                continue
            new_text = apply_text(text)
            if new_text != text:
                path.write_text(new_text, encoding="utf-8")


def delete_smb_only() -> None:
    for name in DELETE_FILES:
        p = SRC / name
        if p.exists():
            p.unlink()


def patch_library_routes() -> None:
    routes = SRC / "library-routes.ts"
    if not routes.exists():
        return
    text = routes.read_text(encoding="utf-8")
    text = text.replace('"/api/library/', '"/api/library/')
    alias = """
  // Legacy alias: /api/library/* → /api/library/* (one release).
  app.all("/api/library/*", async (c) => {
    const url = new URL(c.req.url);
    url.pathname = url.pathname.replace("/api/library", "/api/library");
    return app.fetch(
      new Request(url, {
        method: c.req.method,
        headers: c.req.raw.headers,
        body: c.req.raw.body,
        duplex: "half",
      } as RequestInit)
    );
  });

"""
    needle = "export function registerLibraryRoutes("
    if needle in text and alias.strip() not in text:
        idx = text.find("): void {")
        if idx != -1:
            idx = text.find("{", idx) + 1
            text = text[:idx] + alias + text[idx:]
    routes.write_text(text, encoding="utf-8")


def main() -> None:
    rename_files()
    process_tree()
    delete_smb_only()
    patch_library_routes()
    print("Server de-SMB refactor script complete.")


if __name__ == "__main__":
    main()
