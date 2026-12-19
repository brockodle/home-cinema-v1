import { parse } from "dotenv";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

/**
 * Load `.env` files so **earlier paths win** for each key, but **never replace
 * variables already set in the process environment** (Docker, `PORT=… node …`,
 * CI secrets).
 *
 * Order: repo root → parent of cwd → cwd. Same as before, without clobbering
 * existing `process.env`.
 */
const repoRootEnv = path.resolve(__dirname, "..", "..", ".env");
const parentOfCwdEnv = path.resolve(process.cwd(), "..", ".env");
const cwdEnv = path.resolve(process.cwd(), ".env");

const orderedPaths = [...new Set([repoRootEnv, parentOfCwdEnv, cwdEnv])];

for (const envPath of orderedPaths) {
  if (!existsSync(envPath)) continue;
  const parsed = parse(readFileSync(envPath, "utf8"));
  for (const [key, value] of Object.entries(parsed)) {
    if (process.env[key] === undefined) {
      process.env[key] = value;
    }
  }
}

const sshHost = (
  process.env.LIBRARY_SSH_HOST ??
  process.env.SSH_LIBRARY_HOST ??
  ""
).trim();
const sshUser = Boolean(
  (
    process.env.LIBRARY_SSH_USER ??
    process.env.SSH_LIBRARY_USER ??
    process.env.SMB_USERNAME ??
    ""
  ).trim()
);
const sshPass = Boolean(
  (
    process.env.LIBRARY_SSH_PASSWORD ??
    process.env.SSH_LIBRARY_PASSWORD ??
    process.env.SMB_PASSWORD ??
    ""
  ).trim() ||
    (
      process.env.LIBRARY_SSH_PASSWORD_FILE ??
      process.env.SSH_LIBRARY_PASSWORD_FILE ??
      process.env.SMB_PASSWORD_FILE ??
      ""
    ).trim()
);
const libraryAuthMode = (process.env.SMB_AUTH_MODE ?? "password").trim() || "password";
const smbUser = Boolean((process.env.SMB_USERNAME ?? "").trim());
const smbPass = Boolean((process.env.SMB_PASSWORD ?? "").trim());
const smbPwFile = Boolean((process.env.SMB_PASSWORD_FILE ?? "").trim());
const smbLibUrl = Boolean((process.env.SMB_LIBRARY_URL ?? "").trim());
const smbLibRoots = Boolean((process.env.SMB_LIBRARY_ROOTS ?? "").trim());
const mediaMap =
  Boolean((process.env.MEDIA_PATH_MAP_JSON ?? "").trim()) ||
  Boolean((process.env.MEDIA_PATH_MAP_MOVIES ?? "").trim()) ||
  Boolean((process.env.MEDIA_PATH_MAP_TV ?? "").trim()) ||
  Boolean((process.env.MEDIA_PATH_MAP_MUSIC ?? "").trim());
if (sshHost) {
  console.log(
    `[Home Cinema] Loaded .env — LIBRARY_SSH_HOST=${sshHost}, LIBRARY_SSH_USER=${sshUser ? "set" : "—"}, LIBRARY_SSH_PASSWORD=${sshPass ? "set" : "—"}, MEDIA_PATH_MAP_*=${mediaMap ? "set" : "—"}`
  );
} else {
  console.log(
    `[Home Cinema] Loaded .env — SMB_AUTH_MODE=${libraryAuthMode}, SMB_USERNAME=${smbUser ? "set" : "—"}, SMB_PASSWORD=${smbPass ? "set" : "—"}, SMB_PASSWORD_FILE=${smbPwFile ? "set" : "—"}, SMB_LIBRARY_ROOTS=${smbLibRoots ? "set" : "—"}, SMB_LIBRARY_URL=${smbLibUrl ? "set" : "—"}, MEDIA_PATH_MAP_*=${mediaMap ? "set" : "—"}`
  );
}
const igdbId = Boolean((process.env.IGDB_CLIENT_ID ?? "").trim());
const igdbSecret = Boolean((process.env.IGDB_CLIENT_SECRET ?? "").trim());
if (igdbId || igdbSecret) {
  console.log(
    `[Home Cinema] IGDB: client_id=${igdbId ? "set" : "—"}, client_secret=${igdbSecret ? "set" : "—"}`
  );
}
