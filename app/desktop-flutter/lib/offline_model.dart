/// How Home Cinema desktop treats **server-primary** data and local caches.
///
/// **LAN server required for library**
/// The desktop app loads browse/detail data from `HOMECINEMA_BASE_URL` on each
/// session. The NAS owns discovery (FS watch + low-priority timers); the client
/// never POSTs silent incremental/metadata jobs without an explicit Sync/Refresh.
///
/// **What is cached on disk**
/// - **Posters / artwork**: thin LRU of **server** WebP bytes under app support
///   (`posters/`, capped ~256MB) — no client re-encode.
/// - **Library roots**: optional roots cache for direct-play path resolution.
/// - Auth + small UI prefs only. Legacy catalog JSON dumps are deleted on boot.
///
/// **What is cached in memory only (session)**
/// - Optional short-lived catalog snapshot / page cache.
/// - Detail bundles (`DetailBundleCache` LRU) for titles opened this session.
///
/// **Split NAS deploy (typical)**
/// - **Metadata / catalog**: HTTP API on the NAS (`HOMECINEMA_BASE_URL`).
/// - **Video bytes**: direct SSH/SFTP to `/mnt/*` paths on the NAS using
///   `LIBRARY_SSH_HOST`, `LIBRARY_SSH_USER`, and password from `.env`
///   (libVLC opens `sftp://…`). HTTP Range via the API is fallback only.
///
/// **When the API is unreachable**
/// Show a retry screen. The app does not fall back to a stale on-disk catalog
/// clone. Playback still requires network access to the NAS for media bytes.
library;
