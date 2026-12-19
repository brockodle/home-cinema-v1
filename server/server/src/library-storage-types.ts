export type LibraryByteRange = { start?: number; end?: number };

export type LibraryDirEntry = {
  name: string;
  isDirectory: boolean;
  size?: number;
};

/** Normalize odd directory entry names from remote listings (`./Movies` → `Movies`). */
export function normalizeLibraryEntryDisplayName(raw: string): string {
  let s = raw.replace(/\0/g, "").trim();
  for (;;) {
    if (s.startsWith("./")) {
      s = s.slice(2);
      continue;
    }
    if (s.startsWith(".\\")) {
      s = s.slice(2);
      continue;
    }
    break;
  }
  return s;
}
