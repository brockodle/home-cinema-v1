/** Read env with canonical `LIBRARY_*` keys and legacy `SMB_*` fallbacks. */

export function readLibraryEnvTrimmed(...keys: string[]): string {
  for (const key of keys) {
    const v = (process.env[key] ?? "").trim();
    if (v) return v;
  }
  return "";
}

export function readLibraryEnvNumber(
  keys: string[],
  fallback: number,
  opts?: { min?: number; max?: number }
): number {
  const raw = readLibraryEnvTrimmed(...keys);
  if (raw === "") return fallback;
  let n = Math.floor(Number(raw) || 0);
  if (opts?.min != null) n = Math.max(opts.min, n);
  if (opts?.max != null) n = Math.min(opts.max, n);
  return n;
}

export function warnLegacySmbConfig(source: string): void {
  console.warn(
    `[Home Cinema] Ignoring legacy SMB config (${source}). Use localPath rows with LIBRARY_SSH_* when the server runs off-host.`
  );
}

export function libraryCatalogAutoReconcileHours(): number {
  return readLibraryEnvNumber(
    ["LIBRARY_CATALOG_AUTO_RECONCILE_HOURS", "SMB_CATALOG_AUTO_RECONCILE_HOURS"],
    12,
    { min: 0, max: 24 * 14 }
  );
}

export function libraryCatalogFsPollSeconds(allLocalRoots: boolean): number {
  const secRaw = readLibraryEnvTrimmed(
    "LIBRARY_CATALOG_FS_POLL_SECONDS",
    "SMB_CATALOG_FS_POLL_SECONDS"
  );
  const minLegacyRaw = readLibraryEnvTrimmed(
    "LIBRARY_CATALOG_FS_POLL_MINUTES",
    "SMB_CATALOG_FS_POLL_MINUTES"
  );
  if (secRaw !== "") {
    return readLibraryEnvNumber(
      ["LIBRARY_CATALOG_FS_POLL_SECONDS", "SMB_CATALOG_FS_POLL_SECONDS"],
      0,
      { min: 0, max: 86400 }
    );
  }
  if (minLegacyRaw !== "") {
    return readLibraryEnvNumber(
      ["LIBRARY_CATALOG_FS_POLL_MINUTES", "SMB_CATALOG_FS_POLL_MINUTES"],
      0,
      { min: 0, max: 1440 }
    ) * 60;
  }
  return allLocalRoots ? 300 : 45;
}

export function libraryCatalogStartupReconcileSeconds(): number {
  return readLibraryEnvNumber(
    ["LIBRARY_CATALOG_STARTUP_RECONCILE_SECONDS", "SMB_CATALOG_STARTUP_RECONCILE_SECONDS"],
    60,
    { min: 0, max: 3600 }
  );
}

export function libraryMetadataPeriodicRefreshHours(): number {
  return readLibraryEnvNumber(
    ["LIBRARY_METADATA_PERIODIC_REFRESH_HOURS", "SMB_METADATA_PERIODIC_REFRESH_HOURS"],
    12,
    { min: 0, max: 24 * 14 }
  );
}

/** Standalone path disk sync interval (hours). `0` = run only after scheduled reconcile. */
export function libraryPathDiskSyncHours(): number {
  return readLibraryEnvNumber(
    ["LIBRARY_PATH_DISK_SYNC_HOURS", "SMB_PATH_DISK_SYNC_HOURS"],
    0,
    { min: 0, max: 24 * 14 }
  );
}
