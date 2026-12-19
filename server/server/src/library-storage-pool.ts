import type { Readable } from "node:stream";
import type { LibraryFileRef } from "./library-file-ref.js";
import {
  localGetReadStream,
  localListDirectory,
  localMkdirDirectory,
  localRemoveFile,
  localRenameEntry,
  localStat,
} from "./local-file-ops.js";
import type { LibraryByteRange, LibraryDirEntry } from "./library-storage-types.js";
import {
  sshGetReadStream,
  sshListDirectory,
  sshMkdirDirectory,
  sshRemoveFile,
  sshRenameEntry,
  sshStat,
} from "./ssh-sftp-pool.js";

export type { LibraryDirEntry, LibraryByteRange };

export type LibraryStoragePool = {
  listDirectory(ref: LibraryFileRef): Promise<LibraryDirEntry[]>;
  stat(ref: LibraryFileRef): Promise<{ size: number }>;
  getReadStream(ref: LibraryFileRef, range?: LibraryByteRange): Promise<Readable>;
  mkdirDirectory(ref: LibraryFileRef): Promise<void>;
  renameEntry(oldRef: LibraryFileRef, newRef: LibraryFileRef): Promise<void>;
  removeFile(ref: LibraryFileRef): Promise<void>;
};

export function createLibraryStoragePool(): LibraryStoragePool {
  return {
    async listDirectory(ref) {
      if (ref.backend === "local") {
        return localListDirectory(ref.absolutePath);
      }
      return sshListDirectory(ref.remotePath);
    },
    async stat(ref) {
      if (ref.backend === "local") {
        return localStat(ref.absolutePath);
      }
      return sshStat(ref.remotePath);
    },
    async getReadStream(ref, range) {
      if (ref.backend === "local") {
        return localGetReadStream(ref.absolutePath, range);
      }
      return sshGetReadStream(ref.remotePath, range);
    },
    async mkdirDirectory(ref) {
      if (ref.backend === "local") {
        return localMkdirDirectory(ref.absolutePath);
      }
      return sshMkdirDirectory(ref.remotePath);
    },
    async renameEntry(oldRef, newRef) {
      if (oldRef.backend === "local" && newRef.backend === "local") {
        return localRenameEntry(oldRef.absolutePath, newRef.absolutePath);
      }
      if (oldRef.backend === "ssh" && newRef.backend === "ssh") {
        return sshRenameEntry(oldRef.remotePath, newRef.remotePath);
      }
      throw new Error("Cannot rename across different storage backends");
    },
    async removeFile(ref) {
      if (ref.backend === "local") {
        return localRemoveFile(ref.absolutePath);
      }
      return sshRemoveFile(ref.remotePath);
    },
  };
}
