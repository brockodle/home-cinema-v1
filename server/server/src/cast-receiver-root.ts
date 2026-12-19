import { accessSync, constants } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

/** Directory containing index.html for /cast-receiver/ static hosting. */
export function resolveCastReceiverRoot(): string {
  const fromEnv = (process.env.CAST_RECEIVER_DIR ?? "").trim();
  if (fromEnv) {
    return path.resolve(fromEnv);
  }
  const candidates = [
    path.join(__dirname, "..", "..", "cast-receiver"),
    path.join(process.cwd(), "cast-receiver"),
    path.join(process.cwd(), "..", "cast-receiver"),
  ];
  for (const dir of candidates) {
    try {
      accessSync(path.join(dir, "index.html"), constants.R_OK);
      return dir;
    } catch {
      /* try next */
    }
  }
  return candidates[0];
}
