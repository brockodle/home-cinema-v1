/** Public base URL for cast/clients (formerly misnamed under plex.ts). */
export function publicAppUrl(): string {
  return (process.env.PUBLIC_APP_URL ?? "http://127.0.0.1:8787").replace(
    /\/$/,
    ""
  );
}
