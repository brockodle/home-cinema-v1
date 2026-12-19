/** Known platform folder names under ROM_LIBRARY_ROOT. */
export const PLATFORM_FOLDERS = [
  "GB",
  "GBC",
  "SNES",
  "PS1",
  "PS2",
  "PC",
  "NES",
  "N64",
  "GBA",
  "MD",
  "GEN",
] as const;

export type RomPlatform = string;

const EXTENSION_PLATFORM: Record<string, RomPlatform> = {
  ".gb": "GB",
  ".gbc": "GBC",
  ".nes": "NES",
  ".sfc": "SNES",
  ".smc": "SNES",
  ".fig": "SNES",
  ".n64": "N64",
  ".z64": "N64",
  ".v64": "N64",
  ".gba": "GBA",
  ".md": "MD",
  ".gen": "GEN",
  ".smd": "MD",
  ".bin": "PS1",
  ".cue": "PS1",
  ".iso": "PS2",
  ".img": "PS2",
  ".zip": "MULTI",
  ".7z": "MULTI",
};

const ROM_EXTENSIONS = new Set(Object.keys(EXTENSION_PLATFORM));

/** Platforms that never play in-browser (no WASM core or too heavy). */
const DOWNLOAD_ONLY_PLATFORMS = new Set([
  "PS2",
  "PC",
  "MD",
  "GEN",
  "MULTI",
  "UNKNOWN",
]);

/** EmulatorJS core id per platform (see emulatorjs.org cores docs). */
const EMULATORJS_CORE: Record<string, string> = {
  GB: "gb",
  GBC: "gb",
  NES: "nes",
  SNES: "snes",
  GBA: "gba",
  N64: "n64",
  PS1: "psx",
};

export function isRomExtension(filename: string): boolean {
  const lower = filename.toLowerCase();
  if (lower.endsWith(".part")) return false;
  const dot = lower.lastIndexOf(".");
  if (dot < 0) return false;
  return ROM_EXTENSIONS.has(lower.slice(dot));
}

export function platformFromPath(
  relativePath: string,
  filename: string
): RomPlatform {
  const top = relativePath.split(/[/\\]/)[0]?.toUpperCase() ?? "";
  if (top && PLATFORM_FOLDERS.some((p) => p.toUpperCase() === top)) {
    if (top === "GB" && filename.toLowerCase().endsWith(".gbc")) {
      return "GBC";
    }
    return top;
  }
  const lower = filename.toLowerCase();
  const dot = lower.lastIndexOf(".");
  if (dot >= 0) {
    const ext = lower.slice(dot);
    const mapped = EXTENSION_PLATFORM[ext];
    if (mapped && mapped !== "MULTI") return mapped;
  }
  return top || "UNKNOWN";
}

export function recommendedEmulatorKey(platform: RomPlatform): string {
  return platform.toUpperCase();
}

export function emulatorJsCoreForPlatform(platform: RomPlatform): string | null {
  const key = platform.toUpperCase();
  if (DOWNLOAD_ONLY_PLATFORMS.has(key)) return null;
  return EMULATORJS_CORE[key] ?? null;
}

export function isBiosPath(relativePath: string): boolean {
  const top = relativePath.split(/[/\\]/)[0]?.toLowerCase() ?? "";
  return top === "_bios";
}
