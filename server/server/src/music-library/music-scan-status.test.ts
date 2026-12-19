import assert from "node:assert/strict";
import { afterEach, describe, it } from "node:test";
import {
  getCatalogBuildStatus,
  isMusicCategoryRefreshActivelyRunning,
  markCatalogCancelledUnlessInteractiveRefreshQueued,
  patchCatalogBuildStatusForTests,
  requestUserCatalogCancel,
  resetCatalogMutationQueueForTests,
  runCatalogMutation,
} from "../library-catalog.js";

describe("music scan catalog status", () => {
  afterEach(() => {
    resetCatalogMutationQueueForTests();
  });
  it("isMusicCategoryRefreshActivelyRunning is true during Pass 2", () => {
    patchCatalogBuildStatusForTests({
      running: true,
      categoryRefresh: "music",
      phase: "music_remote",
      statusDetail: "Pass 2: Artist (1/10)",
    });
    assert.equal(isMusicCategoryRefreshActivelyRunning(), true);
  });

  it("markCatalogCancelled does not regress music_remote to queued", () => {
    patchCatalogBuildStatusForTests({
      running: true,
      categoryRefresh: "music",
      phase: "music_remote",
      statusDetail: "Pass 2: Artist (3/10)",
      musicCurrentArtistIndex: 3,
      totalToEnrich: 10,
    });
    markCatalogCancelledUnlessInteractiveRefreshQueued();
    const s = getCatalogBuildStatus();
    assert.equal(s.phase, "music_remote");
    assert.equal(s.statusDetail, "Pass 2: Artist (3/10)");
    assert.equal(s.musicCurrentArtistIndex, 3);
  });

  it("markCatalogCancelled sets cancelled when no active music scan", () => {
    patchCatalogBuildStatusForTests({
      running: true,
      categoryRefresh: "tv",
      phase: "enrich",
      statusDetail: "Enriching…",
    });
    markCatalogCancelledUnlessInteractiveRefreshQueued();
    const s = getCatalogBuildStatus();
    assert.equal(s.phase, "cancelled");
    assert.equal(s.running, false);
  });

  it("requestUserCatalogCancel sets cancelled during active music scan", () => {
    patchCatalogBuildStatusForTests({
      running: true,
      categoryRefresh: "music",
      phase: "music_remote",
      statusDetail: "Pass 2: Artist (3/10)",
    });
    requestUserCatalogCancel();
    const s = getCatalogBuildStatus();
    assert.equal(s.phase, "cancelled");
    assert.equal(s.running, false);
  });

  it("markCatalogCancelled stays cancelled after user Stop (not queued)", () => {
    requestUserCatalogCancel();
    markCatalogCancelledUnlessInteractiveRefreshQueued();
    const s = getCatalogBuildStatus();
    assert.equal(s.phase, "cancelled");
    assert.equal(s.running, false);
    assert.equal(s.statusDetail, "Cancelled");
  });

  it("markCatalogCancelled preserves queued category refresh detail", async () => {
    let release: () => void = () => {};
    const gate = new Promise<void>((resolve) => {
      release = resolve;
    });
    void runCatalogMutation(async () => {
      await gate;
      return {};
    }, "interactive", "reconcile");
    await new Promise<void>((r) => setTimeout(r, 25));

    patchCatalogBuildStatusForTests({
      running: true,
      categoryRefresh: "movie",
      phase: "queued",
      statusDetail: "movie refresh queued (waiting for current job)…",
    });
    markCatalogCancelledUnlessInteractiveRefreshQueued();
    const s = getCatalogBuildStatus();
    assert.equal(s.phase, "queued");
    assert.equal(s.categoryRefresh, "movie");
    assert.equal(
      s.statusDetail,
      "movie refresh queued (waiting for current job)…"
    );
    release();
  });

  it("markCatalogCancelled preserves enrich phase during category refresh", async () => {
    let release: () => void = () => {};
    const gate = new Promise<void>((resolve) => {
      release = resolve;
    });
    void runCatalogMutation(async () => {
      await gate;
      return {};
    }, "interactive", "reconcile");
    await new Promise<void>((r) => setTimeout(r, 25));

    patchCatalogBuildStatusForTests({
      running: true,
      categoryRefresh: "movie",
      phase: "enrich",
      statusDetail: "movie: enriching 3 / 100",
      enrichedCount: 3,
      totalToEnrich: 100,
    });
    markCatalogCancelledUnlessInteractiveRefreshQueued();
    const s = getCatalogBuildStatus();
    assert.equal(s.phase, "enrich");
    assert.equal(s.categoryRefresh, "movie");
    assert.equal(s.statusDetail, "movie: enriching 3 / 100");
    release();
  });
});
