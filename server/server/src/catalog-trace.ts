/**
 * Verbose catalog / mutation logging for Docker and local debugging.
 * Enable with HOMECINEMA_CATALOG_TRACE=verbose (independent of HOMECINEMA_HTTP_TRACE).
 */

function envRaw(): string {
  return (process.env.HOMECINEMA_CATALOG_TRACE ?? "").trim().toLowerCase();
}

export function isCatalogTraceVerbose(): boolean {
  const v = envRaw();
  if (v === "0" || v === "off" || v === "false" || v === "no") return false;
  return (
    v === "1" ||
    v === "verbose" ||
    v === "true" ||
    v === "yes" ||
    v === "all"
  );
}

function ts(): string {
  return new Date().toISOString();
}

export function logCatalogTrace(
  category: string,
  message: string,
  fields?: Record<string, unknown>
): void {
  if (!isCatalogTraceVerbose()) return;
  const extra =
    fields != null && Object.keys(fields).length > 0
      ? ` ${JSON.stringify(fields)}`
      : "";
  console.log(`[${ts()}] [catalog:${category}] ${message}${extra}`);
}
