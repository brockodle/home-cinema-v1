import assert from "node:assert/strict";
import { after, before, describe, it } from "node:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import {
  mergePlaybackProgressEntries,
  mergePlaybackProgressRow,
  putPlaybackProgress,
  getPlaybackProgress,
  listPlaybackProgress,
} from "./playback-progress.js";

describe("putPlaybackProgress completed", () => {
  let dir = "";

  before(async () => {
    dir = await mkdtemp(path.join(tmpdir(), "hc-progress-"));
    process.env.PLAYBACK_PROGRESS_FILE = path.join(dir, "progress.json");
  });

  after(async () => {
    delete process.env.PLAYBACK_PROGRESS_FILE;
    if (dir) await rm(dir, { recursive: true, force: true });
  });

  it("snaps position to duration when completed", async () => {
    await putPlaybackProgress({
      root: 0,
      path: "Movies/Foo.mkv",
      positionSec: 12,
      durationSec: 7200,
      completed: true,
    });
    const row = await getPlaybackProgress(0, "Movies/Foo.mkv");
    assert.equal(row?.completed, true);
    assert.equal(row?.positionSec, 7200);
    assert.equal(row?.durationSec, 7200);
  });

  it("keeps completed when a position-only PUT omits completed", async () => {
    await putPlaybackProgress({
      root: 0,
      path: "TV/Show/S01E01.mkv",
      positionSec: 1800,
      durationSec: 1800,
      completed: true,
    });
    await putPlaybackProgress({
      root: 0,
      path: "TV/Show/S01E01.mkv",
      positionSec: 120,
      durationSec: 1800,
      completed: false,
    });
    const row = await getPlaybackProgress(0, "TV/Show/S01E01.mkv");
    assert.equal(row?.completed, true);
    assert.equal(row?.positionSec, 1800);
  });

  it("clears completed when clearCompleted is set (rewatch)", async () => {
    await putPlaybackProgress({
      root: 0,
      path: "TV/Show/S01E02.mkv",
      positionSec: 1800,
      durationSec: 1800,
      completed: true,
    });
    await putPlaybackProgress({
      root: 0,
      path: "TV/Show/S01E02.mkv",
      positionSec: 45,
      durationSec: 1800,
      completed: false,
      clearCompleted: true,
    });
    const row = await getPlaybackProgress(0, "TV/Show/S01E02.mkv");
    assert.equal(row?.completed, undefined);
    assert.equal(row?.positionSec, 45);
    assert.equal(row?.durationSec, 1800);
  });

  it("serializes concurrent PUTs without losing rows", async () => {
    await Promise.all([
      putPlaybackProgress({
        root: 0,
        path: "TV/Show/S01E01.mkv",
        positionSec: 1,
        completed: true,
      }),
      putPlaybackProgress({
        root: 0,
        path: "TV/Show/S01E02.mkv",
        positionSec: 1,
        completed: true,
      }),
      putPlaybackProgress({
        root: 0,
        path: "TV/Show/S01E03.mkv",
        positionSec: 1,
        completed: true,
      }),
    ]);
    const a = await getPlaybackProgress(0, "TV/Show/S01E01.mkv");
    const b = await getPlaybackProgress(0, "TV/Show/S01E02.mkv");
    const c = await getPlaybackProgress(0, "TV/Show/S01E03.mkv");
    assert.equal(a?.completed, true);
    assert.equal(b?.completed, true);
    assert.equal(c?.completed, true);
  });

  it("honors limit and offset on listPlaybackProgress", async () => {
    for (let i = 0; i < 5; i++) {
      await putPlaybackProgress({
        root: 0,
        path: `Movies/Lim${i}.mkv`,
        positionSec: 10 + i,
        durationSec: 100,
      });
    }
    const limited = await listPlaybackProgress({ limit: 2 });
    assert.equal(limited.length, 2);
    const offset = await listPlaybackProgress({ limit: 2, offset: 2 });
    assert.equal(offset.length, 2);
    assert.notEqual(limited[0]?.path, offset[0]?.path);
  });
});

describe("mergePlaybackProgressRow", () => {
  it("adds Plex watched without downgrading local completed progress", () => {
    const merged = mergePlaybackProgressRow(
      {
        root: 0,
        path: "TV/Show/S01E01.mkv",
        positionSec: 1800,
        durationSec: 1800,
        updatedAt: "2026-06-16T10:00:00.000Z",
        completed: true,
      },
      {
        root: 0,
        path: "TV/Show/S01E01.mkv",
        positionSec: 300,
        durationSec: 1800,
        updatedAt: "2026-06-16T11:00:00.000Z",
        completed: false,
      }
    );
    assert.equal(merged.completed, true);
    assert.equal(merged.positionSec, 1800);
    assert.equal(merged.updatedAt, "2026-06-16T11:00:00.000Z");
  });

  it("uses newer timestamp for in-progress position", () => {
    const merged = mergePlaybackProgressRow(
      {
        root: 0,
        path: "TV/Show/S01E04.mkv",
        positionSec: 500,
        durationSec: 1800,
        updatedAt: "2026-06-16T10:00:00.000Z",
      },
      {
        root: 0,
        path: "TV/Show/S01E04.mkv",
        positionSec: 800,
        durationSec: 1800,
        updatedAt: "2026-06-16T11:00:00.000Z",
      }
    );
    assert.equal(merged.completed, undefined);
    assert.equal(merged.positionSec, 800);
    assert.equal(merged.updatedAt, "2026-06-16T11:00:00.000Z");
  });

  it("keeps local position when local row is newer than stale Plex", () => {
    const merged = mergePlaybackProgressRow(
      {
        root: 0,
        path: "TV/Show/S01E05.mkv",
        positionSec: 900,
        durationSec: 1800,
        updatedAt: "2026-06-16T12:00:00.000Z",
      },
      {
        root: 0,
        path: "TV/Show/S01E05.mkv",
        positionSec: 300,
        durationSec: 1800,
        updatedAt: "2026-06-16T11:00:00.000Z",
      }
    );
    assert.equal(merged.positionSec, 900);
    assert.equal(merged.updatedAt, "2026-06-16T12:00:00.000Z");
  });

  it("imports Plex watched additively when local row is absent", () => {
    const merged = mergePlaybackProgressRow(undefined, {
      root: 0,
      path: "TV/Show/S01E02.mkv",
      positionSec: 1700,
      durationSec: 1700,
      updatedAt: "2026-06-16T11:00:00.000Z",
      completed: true,
      plexRatingKey: "99",
    });
    assert.equal(merged.completed, true);
    assert.equal(merged.positionSec, 1700);
    assert.equal(merged.plexRatingKey, "99");
  });
});

describe("mergePlaybackProgressEntries", () => {
  let dir = "";

  before(async () => {
    dir = await mkdtemp(path.join(tmpdir(), "hc-progress-"));
    process.env.PLAYBACK_PROGRESS_FILE = path.join(dir, "progress.json");
  });

  after(async () => {
    delete process.env.PLAYBACK_PROGRESS_FILE;
    if (dir) await rm(dir, { recursive: true, force: true });
  });

  it("merges Plex in-progress without clearing local completed", async () => {
    await putPlaybackProgress({
      root: 0,
      path: "TV/Show/S01E03.mkv",
      positionSec: 2000,
      durationSec: 2000,
      completed: true,
    });
    await mergePlaybackProgressEntries([
      {
        root: 0,
        path: "TV/Show/S01E03.mkv",
        positionSec: 400,
        durationSec: 2000,
        updatedAt: "2026-06-16T12:00:00.000Z",
        completed: false,
        plexRatingKey: "42",
      },
    ]);
    const row = await getPlaybackProgress(0, "TV/Show/S01E03.mkv");
    assert.equal(row?.completed, true);
    assert.equal(row?.positionSec, 2000);
    assert.equal(row?.plexRatingKey, "42");
  });
});
