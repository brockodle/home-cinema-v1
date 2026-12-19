import { Client, type SFTPWrapper } from "ssh2";
import type { Readable } from "node:stream";
import { loadSshLibraryConfig } from "./ssh-library-env.js";
import type { LibraryDirEntry, LibraryByteRange } from "./library-storage-types.js";

type SftpDirEntry = {
  filename: string;
  attrs: { mode: number; size: number };
};

type SftpFileAttrs = { size: number };

type SftpSession = {
  client: Client;
  sftp: SFTPWrapper;
};

let sessionPromise: Promise<SftpSession> | null = null;

/** Cap concurrent SFTP read streams so posters/remux cannot stampede the NAS. */
function maxSftpReads(): number {
  const raw = Number((process.env.SSH_SFTP_MAX_READS ?? "4").trim());
  if (!Number.isFinite(raw) || raw < 1) return 4;
  return Math.min(16, Math.floor(raw));
}

let readInFlight = 0;
const readWaiters: Array<() => void> = [];

async function acquireSftpReadSlot(): Promise<() => void> {
  const max = maxSftpReads();
  while (readInFlight >= max) {
    await new Promise<void>((resolve) => {
      readWaiters.push(resolve);
    });
  }
  readInFlight++;
  let released = false;
  return () => {
    if (released) return;
    released = true;
    readInFlight = Math.max(0, readInFlight - 1);
    const next = readWaiters.shift();
    if (next) next();
  };
}

function resetSession(): void {
  sessionPromise = null;
}

function connectSftp(): Promise<SftpSession> {
  const cfg = loadSshLibraryConfig();
  if (!cfg) {
    return Promise.reject(new Error("SSH library is not configured"));
  }
  return new Promise((resolve, reject) => {
    const client = new Client();
    client
      .on("ready", () => {
        client.sftp((err, sftp) => {
          if (err) {
            client.end();
            reject(err);
            return;
          }
          resolve({ client, sftp });
        });
      })
      .on("error", (err) => {
        reject(err);
      })
      .connect({
        host: cfg.host,
        port: cfg.port,
        username: cfg.username,
        password: cfg.password,
        readyTimeout: 20000,
      });
  });
}

async function withSftp<T>(fn: (sftp: SFTPWrapper) => Promise<T>): Promise<T> {
  if (!sessionPromise) {
    sessionPromise = connectSftp();
  }
  try {
    const { sftp } = await sessionPromise;
    return await fn(sftp);
  } catch (e) {
    resetSession();
    throw e;
  }
}

function promisifySftp<T>(
  fn: (cb: (err: Error | null | undefined, result?: T) => void) => void
): Promise<T> {
  return new Promise((resolve, reject) => {
    fn((err, result) => {
      if (err) reject(err);
      else resolve(result as T);
    });
  });
}

export async function sshListDirectory(remoteDir: string): Promise<LibraryDirEntry[]> {
  return withSftp(async (sftp) => {
    const list = await promisifySftp<SftpDirEntry[]>(
      (cb) => sftp.readdir(remoteDir, cb) as never
    );
    const out: LibraryDirEntry[] = [];
    for (const ent of list) {
      const name = ent.filename;
      if (!name || name === "." || name === "..") continue;
      const isDir = (ent.attrs.mode & 0o170000) === 0o040000;
      out.push({
        name,
        isDirectory: isDir,
        size: isDir ? undefined : ent.attrs.size,
      });
    }
    return out;
  });
}

export async function sshStat(remotePath: string): Promise<{ size: number }> {
  return withSftp(async (sftp) => {
    const attrs = await promisifySftp<SftpFileAttrs>(
      (cb) => sftp.stat(remotePath, cb) as never
    );
    return { size: attrs.size };
  });
}

/**
 * Open a remote read stream.
 *
 * Do **not** await the first `readable` byte while holding a read slot: when
 * browsers abort mid-handshake (or SFTP stalls), slots never release and
 * every later `/api/library/file` hang — music shows only the video NP DELETE.
 */
export async function sshGetReadStream(
  remotePath: string,
  range?: LibraryByteRange
): Promise<Readable> {
  const release = await acquireSftpReadSlot();
  let slotReleased = false;
  const releaseOnce = () => {
    if (slotReleased) return;
    slotReleased = true;
    release();
  };
  try {
    const stream = await withSftp(async (sftp) => {
      const opts =
        range != null ? { start: range.start, end: range.end } : undefined;
      return sftp.createReadStream(remotePath, opts) as Readable;
    });
    stream.once("close", releaseOnce);
    stream.once("end", releaseOnce);
    stream.once("error", releaseOnce);
    return stream;
  } catch (e) {
    releaseOnce();
    throw e;
  }
}

export async function sshMkdirDirectory(remoteDir: string): Promise<void> {
  await withSftp(async (sftp) => {
    await promisifySftp<void>((cb) => sftp.mkdir(remoteDir, cb) as never);
  });
}

export async function sshRenameEntry(
  oldRemote: string,
  newRemote: string
): Promise<void> {
  await withSftp(async (sftp) => {
    await promisifySftp<void>(
      (cb) => sftp.rename(oldRemote, newRemote, cb) as never
    );
  });
}

export async function sshRemoveFile(remotePath: string): Promise<void> {
  await withSftp(async (sftp) => {
    await promisifySftp<void>((cb) => sftp.unlink(remotePath, cb) as never);
  });
}

/** Verify remote directory exists (catalog root resolve). */
export async function sshAccessDirectory(remoteDir: string): Promise<void> {
  await sshListDirectory(remoteDir);
}

export function closeSshSftpSession(): void {
  if (!sessionPromise) return;
  void sessionPromise
    .then(({ client }) => {
      client.end();
    })
    .catch(() => {
      /* ignore */
    });
  resetSession();
}
