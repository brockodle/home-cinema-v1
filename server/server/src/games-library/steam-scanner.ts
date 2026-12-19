import { readdir, readFile, stat } from "node:fs/promises";
import path from "node:path";
import type { GameInstalledRow, GamesScanSummary } from "./games-library-types.js";
import {
  parseVdf,
  vdfChildObject,
  vdfChildString,
  vdfRootInner,
  type VdfObject,
} from "./steam-vdf-parser.js";

function parseLibraryPathsFromVdf(
  libraryFoldersPath: string,
  content: string
): string[] {
  const parsed = parseVdf(content);
  const root = vdfRootInner(parsed);
  const paths: string[] = [];
  for (const [, val] of Object.entries(root)) {
    if (!val || typeof val !== "object" || Array.isArray(val)) continue;
    const folder = val as VdfObject;
    const p = vdfChildString(folder, "path");
    if (p) paths.push(p);
  }
  if (paths.length === 0) {
    const parent = path.dirname(libraryFoldersPath);
    paths.push(parent);
  }
  return paths;
}

async function pathExists(p: string): Promise<boolean> {
  try {
    await stat(p);
    return true;
  } catch {
    return false;
  }
}

async function parseAppManifest(
  manifestPath: string,
  libraryFolder: string
): Promise<GameInstalledRow | null> {
  try {
    const raw = await readFile(manifestPath, "utf8");
    const parsed = parseVdf(raw);
    const state = vdfRootInner(parsed);
    const appid = vdfChildString(state, "appid");
    const name = vdfChildString(state, "name");
    const installdir = vdfChildString(state, "installdir");
    if (!appid || !installdir) return null;
    const stateFlagsRaw = vdfChildString(state, "StateFlags");
    const stateFlags =
      stateFlagsRaw !== undefined ? Number.parseInt(stateFlagsRaw, 10) : undefined;
    const steamapps = path.join(libraryFolder, "steamapps");
    const installPath = path.join(steamapps, "common", installdir);
    return {
      steamAppId: appid,
      name: name?.trim() || `Steam ${appid}`,
      installDir: installdir,
      installPath,
      libraryFolder,
      stateFlags: Number.isFinite(stateFlags) ? stateFlags : undefined,
    };
  } catch (e) {
    throw e instanceof Error ? e : new Error(String(e));
  }
}

async function scanSteamappsDir(
  steamappsDir: string,
  summary: GamesScanSummary
): Promise<GameInstalledRow[]> {
  const rows: GameInstalledRow[] = [];
  const libraryFolder = path.dirname(steamappsDir);
  if (!(await pathExists(steamappsDir))) {
    summary.errors.push(`steamapps missing: ${steamappsDir}`);
    return rows;
  }
  let names: string[];
  try {
    names = await readdir(steamappsDir);
  } catch (e) {
    summary.errors.push(
      `readdir failed ${steamappsDir}: ${e instanceof Error ? e.message : String(e)}`
    );
    return rows;
  }
  for (const name of names) {
    if (!/^appmanifest_\d+\.acf$/i.test(name)) continue;
    const manifestPath = path.join(steamappsDir, name);
    try {
      const row = await parseAppManifest(manifestPath, libraryFolder);
      if (row) {
        rows.push(row);
        summary.manifestsParsed++;
      } else {
        summary.manifestsSkipped++;
      }
    } catch (e) {
      summary.manifestsSkipped++;
      summary.errors.push(
        `${name}: ${e instanceof Error ? e.message : String(e)}`
      );
    }
  }
  return rows;
}

function resolveSteamappsDirs(roots: string[]): string[] {
  const dirs = new Set<string>();
  for (const root of roots) {
    const trimmed = root.trim();
    if (!trimmed) continue;
    const base = path.resolve(trimmed);
    if (base.endsWith(`${path.sep}steamapps`) || base.endsWith("/steamapps")) {
      dirs.add(base);
      continue;
    }
    dirs.add(path.join(base, "steamapps"));
    if (base.endsWith(`${path.sep}Steam`) || base.endsWith("/Steam")) {
      dirs.add(path.join(base, "steamapps"));
    }
  }
  return [...dirs];
}

export function steamLibraryPathsFromEnv(): string[] {
  const raw = (process.env.STEAM_LIBRARY_PATHS ?? "").trim();
  if (!raw) return [];
  return raw
    .split(/[;,]/)
    .map((s) => s.trim())
    .filter(Boolean);
}

export async function scanSteamLibraries(
  extraRoots?: string[]
): Promise<{ rows: GameInstalledRow[]; summary: GamesScanSummary }> {
  const summary: GamesScanSummary = {
    librariesFound: 0,
    manifestsParsed: 0,
    manifestsSkipped: 0,
    errors: [],
  };
  const envRoots = steamLibraryPathsFromEnv();
  const roots = [...envRoots, ...(extraRoots ?? [])];
  const steamappsDirs = resolveSteamappsDirs(roots);
  const seenAppIds = new Set<string>();
  const rows: GameInstalledRow[] = [];

  for (const steamappsDir of steamappsDirs) {
    const libraryFolders = path.join(steamappsDir, "libraryfolders.vdf");
    let scanDirs = [steamappsDir];
    if (await pathExists(libraryFolders)) {
      try {
        const content = await readFile(libraryFolders, "utf8");
        const libPaths = parseLibraryPathsFromVdf(libraryFolders, content);
        scanDirs = libPaths.map((p) => path.join(p, "steamapps"));
        summary.librariesFound += libPaths.length;
      } catch (e) {
        summary.errors.push(
          `libraryfolders.vdf: ${e instanceof Error ? e.message : String(e)}`
        );
        summary.librariesFound++;
      }
    } else {
      summary.librariesFound++;
    }

    const uniqueDirs = [...new Set(scanDirs.map((d) => path.resolve(d)))];
    for (const dir of uniqueDirs) {
      const batch = await scanSteamappsDir(dir, summary);
      for (const row of batch) {
        if (seenAppIds.has(row.steamAppId)) continue;
        seenAppIds.add(row.steamAppId);
        rows.push(row);
      }
    }
  }

  console.log(
    `[Home Cinema] Steam scan: libraries=${summary.librariesFound} manifests=${summary.manifestsParsed} skipped=${summary.manifestsSkipped} games=${rows.length} errors=${summary.errors.length}`
  );
  return { rows, summary };
}
