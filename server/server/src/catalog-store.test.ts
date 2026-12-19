/**
 * Run: `npm run test:catalog-store -w server`
 */
import { after, before, describe, it } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { SqliteCatalogStore } from "./catalog-store/catalog-store.js";
import { setResolvedCatalogStoreMode } from "./catalog-store/catalog-store-env.js";
import { buildSqlCatalogChangesResponse } from "./catalog-store/changelog-store.js";
import type { CatalogItem, CatalogPayload } from "./library-catalog.js";

describe("SqliteCatalogStore", () => {
  let dir: string;
  let prevDb: string | undefined;
  let prevStore: string | undefined;

  before(async () => {
    dir = await mkdtemp(path.join(tmpdir(), "hc-catalog-store-"));
    prevDb = process.env.LIBRARY_CATALOG_DB_FILE;
    prevStore = process.env.LIBRARY_CATALOG_STORE;
    process.env.LIBRARY_CATALOG_DB_FILE = path.join(dir, "catalog.db");
    process.env.LIBRARY_CATALOG_STORE = "sqlite";
    setResolvedCatalogStoreMode("sqlite");
  });

  after(async () => {
    if (prevDb === undefined) delete process.env.LIBRARY_CATALOG_DB_FILE;
    else process.env.LIBRARY_CATALOG_DB_FILE = prevDb;
    if (prevStore === undefined) delete process.env.LIBRARY_CATALOG_STORE;
    else process.env.LIBRARY_CATALOG_STORE = prevStore;
    await rm(dir, { recursive: true, force: true });
  });

  it("persists items and serves browse hubs", async () => {
    const store = new SqliteCatalogStore();
    await store.init();
    const item: CatalogItem = {
      root: 3,
      path: "Legend (1985).mkv",
      category: "movie",
      fileName: "Legend (1985).mkv",
      title: "Legend",
      posterUrl: null,
      overview: null,
      kind: "movie",
      year: 1985,
      tmdbId: 11976,
    };
    const payload: CatalogPayload = {
      version: 3,
      generatedAt: new Date().toISOString(),
      itemCount: 1,
      items: [item],
      catalogRevision: 42,
    };
    store.persistPayload(payload);
    const read = store.readPayload();
    assert.equal(read?.itemCount, 1);
    assert.equal(read?.catalogRevision, 42);
    const browse = store.queryBrowse({
      category: "movie",
      offset: 0,
      limit: 48,
    });
    assert.equal(browse.totalRows, 1);
    assert.equal(browse.rows[0]?.title, "Legend");
  });

  it("builds SQL changelog response", async () => {
    const store = new SqliteCatalogStore();
    await store.init();
    const base = store.readPayload()!;
    const updated: CatalogItem = {
      ...base.items[0]!,
      title: "Legend Updated",
    };
    store.persistPayload({
      ...base,
      items: [updated],
      catalogRevision: 43,
      itemCount: 1,
    });
    const resp = buildSqlCatalogChangesResponse(
      store.getDb(),
      42,
      43,
      base.generatedAt,
      1
    );
    assert.equal(resp.ok, true);
    if ("updated" in resp) {
      assert.equal(resp.updated.length, 1);
      assert.equal(resp.updated[0]?.title, "Legend Updated");
    } else {
      assert.fail("expected updated items in changelog response");
    }
  });
});
