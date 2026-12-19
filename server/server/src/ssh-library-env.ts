import { readFileSync } from "node:fs";

export type SshLibraryConfig = {
  host: string;
  port: number;
  username: string;
  password: string;
};

function readPasswordFile(path: string): string {
  return readFileSync(path, "utf8").replace(/\r?\n$/, "");
}

function firstNonEmpty(...values: (string | undefined)[]): string {
  for (const v of values) {
    const t = (v ?? "").trim();
    if (t) return t;
  }
  return "";
}

/** True when library `localPath` rows should be read over SFTP instead of the local disk. */
export function sshLibraryConfigured(): boolean {
  return firstNonEmpty(process.env.LIBRARY_SSH_HOST, process.env.SSH_LIBRARY_HOST)
    .length > 0;
}

export function loadSshLibraryConfig(): SshLibraryConfig | null {
  const host = firstNonEmpty(
    process.env.LIBRARY_SSH_HOST,
    process.env.SSH_LIBRARY_HOST
  );
  if (!host) return null;

  const username = firstNonEmpty(
    process.env.LIBRARY_SSH_USER,
    process.env.SSH_LIBRARY_USER,
    process.env.SMB_USERNAME
  );
  if (!username) {
    throw new Error(
      "LIBRARY_SSH_HOST is set but LIBRARY_SSH_USER (or SSH_LIBRARY_USER / SMB_USERNAME) is missing."
    );
  }

  let password = firstNonEmpty(
    process.env.LIBRARY_SSH_PASSWORD,
    process.env.SSH_LIBRARY_PASSWORD,
    process.env.SMB_PASSWORD
  );
  if (!password) {
    const pf = firstNonEmpty(
      process.env.LIBRARY_SSH_PASSWORD_FILE,
      process.env.SSH_LIBRARY_PASSWORD_FILE,
      process.env.SMB_PASSWORD_FILE
    );
    if (pf) {
      try {
        password = readPasswordFile(pf);
      } catch (e) {
        throw new Error(
          `SSH password file unreadable (${pf}): ${e instanceof Error ? e.message : e}`
        );
      }
    }
  }
  if (!password) {
    throw new Error(
      "LIBRARY_SSH_HOST is set but no password (LIBRARY_SSH_PASSWORD, SSH_LIBRARY_PASSWORD, SMB_PASSWORD, or *_PASSWORD_FILE)."
    );
  }

  const portRaw = firstNonEmpty(
    process.env.LIBRARY_SSH_PORT,
    process.env.SSH_LIBRARY_PORT,
    "22"
  );
  const port = Math.floor(Number(portRaw) || 22);
  return {
    host,
    port: Number.isFinite(port) && port > 0 ? port : 22,
    username,
    password,
  };
}
