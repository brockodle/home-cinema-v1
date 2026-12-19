import { createReadStream } from "node:fs";
import { readdir, stat, mkdir, rename, unlink } from "node:fs/promises";
import path from "node:path";
import type { Readable } from "node:stream";
import type { LibraryDirEntry, LibraryByteRange } from "./library-storage-types.js";

export async function localListDirectory(absDir: string): Promise<LibraryDirEntry[]> {
  const names = await readdir(absDir, { withFileTypes: true });
  const out: LibraryDirEntry[] = [];
  for (const ent of names) {
    const name = ent.name;
    if (!name || name === "." || name === "..") continue;
    if (ent.isDirectory()) {
      out.push({ name, isDirectory: true });
      continue;
    }
    if (ent.isFile()) {
      let size: number | undefined;
      try {
        const st = await stat(path.join(absDir, name));
        size = st.size;
      } catch {
        size = undefined;
      }
      out.push({ name, isDirectory: false, size });
    }
  }
  return out;
}

export async function localStat(absPath: string): Promise<{ size: number }> {
  const st = await stat(absPath);
  return { size: st.size };
}

export function localGetReadStream(
  absPath: string,
  range?: LibraryByteRange
): Readable {
  const opts =
    range != null
      ? { start: range.start, end: range.end }
      : undefined;
  return createReadStream(absPath, opts);
}

export async function localMkdirDirectory(absDir: string): Promise<void> {
  await mkdir(absDir, { recursive: false });
}

export async function localRenameEntry(
  oldAbs: string,
  newAbs: string
): Promise<void> {
  await rename(oldAbs, newAbs);
}

export async function localRemoveFile(absPath: string): Promise<void> {
  await unlink(absPath);
}
