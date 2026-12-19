PRAGMA journal_mode = WAL;
PRAGMA synchronous = NORMAL;

CREATE TABLE IF NOT EXISTS catalog_meta (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  catalog_revision INTEGER NOT NULL DEFAULT 0,
  generated_at TEXT NOT NULL,
  scan_warnings_json TEXT,
  schema_version INTEGER NOT NULL DEFAULT 1,
  music_local_pass_complete INTEGER,
  music_library_scan_version INTEGER
);

CREATE TABLE IF NOT EXISTS catalog_items (
  root INTEGER NOT NULL,
  norm_path TEXT NOT NULL,
  category TEXT NOT NULL,
  sort_title TEXT NOT NULL DEFAULT '',
  letter TEXT NOT NULL DEFAULT '#',
  year INTEGER,
  content_stamp TEXT,
  item_json TEXT NOT NULL,
  PRIMARY KEY (root, norm_path)
);

CREATE INDEX IF NOT EXISTS idx_catalog_items_category
  ON catalog_items(category);
CREATE INDEX IF NOT EXISTS idx_catalog_items_browse
  ON catalog_items(category, letter, sort_title);

CREATE TABLE IF NOT EXISTS browse_hubs (
  category TEXT NOT NULL,
  hub_key TEXT NOT NULL,
  sort_title TEXT NOT NULL DEFAULT '',
  letter TEXT NOT NULL DEFAULT '#',
  row_json TEXT NOT NULL,
  PRIMARY KEY (category, hub_key)
);

CREATE INDEX IF NOT EXISTS idx_browse_hubs_browse
  ON browse_hubs(category, letter, sort_title);

CREATE TABLE IF NOT EXISTS catalog_changelog (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  revision INTEGER NOT NULL,
  op TEXT NOT NULL CHECK (op IN ('add', 'update', 'remove')),
  root INTEGER NOT NULL,
  norm_path TEXT NOT NULL,
  item_json TEXT
);

CREATE INDEX IF NOT EXISTS idx_catalog_changelog_revision
  ON catalog_changelog(revision);

CREATE TABLE IF NOT EXISTS catalog_metadata (
  cache_key TEXT PRIMARY KEY,
  payload_json TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
