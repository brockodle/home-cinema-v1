import { formatUnknownError } from "./format-unknown-error.js";

/** True when storage stat/remove failed because the path is absent (not auth/network). */
export function isStorageMissingError(e: unknown): boolean {
  if (e == null) return false;
  const msg = formatUnknownError(e).toLowerCase();
  if (
    msg.includes("no such file") ||
    msg.includes("not found") ||
    msg.includes("enoent") ||
    msg.includes("filenamenotfound") ||
    msg.includes("filepathnotfound") ||
    msg.includes("object_name_not_found") ||
    msg.includes("status_object_name_not_found")
  ) {
    return true;
  }
  if (typeof e === "object") {
    const o = e as Record<string, unknown>;
    const code = `${o.code ?? o.errno ?? ""}`.toUpperCase();
    if (code === "ENOENT" || code === "2") return true;
    const hdr = o.header;
    if (hdr && typeof hdr === "object") {
      const st = (hdr as Record<string, unknown>).status;
      if (typeof st === "number") {
        const u = st >>> 0;
        if (u === 0xc0000034 || u === 0xc000003a) return true;
      }
    }
  }
  return false;
}
