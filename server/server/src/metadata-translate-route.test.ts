import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { Hono } from "hono";
import { registerLibraryRoutes } from "./library-routes.js";
import { createLibraryStoragePool } from "./library-storage-pool.js";
import type { LibraryRootEntry } from "./library-root.js";

const testRoots: LibraryRootEntry[] = [
  {
    id: 0,
    label: "test-local",
    url: "file:///tmp/hc-test-library",
    backend: "local",
    localBasePath: "/tmp/hc-test-library",
  },
];

function testApp(): Hono {
  const app = new Hono();
  registerLibraryRoutes(
    app,
    createLibraryStoragePool(),
    testRoots
  );
  return app;
}

describe("metadata-translate routes", () => {
  it("GET translate/capabilities returns scopes", async () => {
    const app = testApp();
    const res = await app.request(
      "/api/library/smb/metadata/translate/capabilities"
    );
    assert.equal(res.status, 200);
    const j = (await res.json()) as {
      ok: boolean;
      scopes: string[];
      asyncSupported: boolean;
    };
    assert.equal(j.ok, true);
    assert.ok(j.scopes.includes("season"));
    assert.ok(j.scopes.includes("show"));
    assert.equal(j.asyncSupported, true);
  });

  it("POST translate-to-english rejects show scope on sync endpoint", async () => {
    const app = testApp();
    const res = await app.request(
      "/api/library/smb/metadata/translate-to-english?root=0&scope=show&tmdbTvId=1",
      { method: "POST" }
    );
    assert.equal(res.status, 400);
    const j = (await res.json()) as { error: string };
    assert.equal(j.error, "use_async_for_batch");
  });

  it("POST translate-to-english-async requires seasonNumber for season scope", async () => {
    const app = testApp();
    const res = await app.request(
      "/api/library/smb/metadata/translate-to-english-async?root=0&scope=season&tmdbTvId=1&showTitle=Show",
      { method: "POST" }
    );
    assert.equal(res.status, 400);
    const j = (await res.json()) as { error: string };
    assert.equal(j.error, "missing_season_number");
  });

  it("GET translate/status returns unknown_job for missing id", async () => {
    const app = testApp();
    const res = await app.request(
      "/api/library/metadata/translate/status?jobId=missing"
    );
    assert.equal(res.status, 200);
    const j = (await res.json()) as { error?: string };
    assert.equal(j.error, "unknown_job");
  });
});
