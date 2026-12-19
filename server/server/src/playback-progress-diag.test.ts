import assert from "node:assert/strict";
import { describe, it } from "node:test";
import type { CatalogItem } from "./library-catalog.js";
import {
  playbackProgressMismatchSample,
  playbackProgressOverlaySample,
  summarizePlaybackProgress,
} from "./playback-progress-diag.js";
import type { PlaybackProgressEntry } from "./playback-progress.js";
import { mergePlaybackProgressRow } from "./playback-progress.js";

const kevinEpisodes: CatalogItem[] = [
  {
    root: 0,
    path: "TV Shows/Kevin Can F**k Himself/Season 1/Kevin Can F**k Himself - S01E01.mkv",
    category: "tv",
    fileName: "Kevin Can F**k Himself - S01E01.mkv",
    title: "Kevin Can F**k Himself",
    posterUrl: null,
  },
  {
    root: 0,
    path: "TV Shows/Kevin Can F**k Himself/Season 1/Kevin Can F**k Himself - S01E02.mkv",
    category: "tv",
    fileName: "Kevin Can F**k Himself - S01E02.mkv",
    title: "Kevin Can F**k Himself",
    posterUrl: null,
  },
];

describe("playback-progress-diag", () => {
  it("counts TV completed rows aligned to catalog", () => {
    const entries: PlaybackProgressEntry[] = [
      {
        root: 0,
        path: kevinEpisodes[1]!.path,
        positionSec: 1800,
        durationSec: 1800,
        updatedAt: "2026-06-20T00:00:00.000Z",
        completed: true,
      },
    ];
    const counts = summarizePlaybackProgress(entries, kevinEpisodes);
    assert.equal(counts.completed, 1);
    assert.equal(counts.tvCompleted, 1);
  });

  it("overlay sample marks watched episodes for show query", () => {
    const entries: PlaybackProgressEntry[] = [
      {
        root: 0,
        path: kevinEpisodes[0]!.path,
        positionSec: 1800,
        durationSec: 1800,
        updatedAt: "2026-06-20T00:00:00.000Z",
        completed: true,
      },
    ];
    const overlay = playbackProgressOverlaySample(entries, kevinEpisodes, "Kevin");
    assert.equal(overlay.length, 2);
    assert.equal(overlay[0]!.completed, true);
    assert.equal(overlay[1]!.completed, false);
  });

  it("flags progress rows missing from catalog", () => {
    const entries: PlaybackProgressEntry[] = [
      {
        root: 0,
        path: "orphan/path.mkv",
        positionSec: 1,
        updatedAt: "2026-06-20T00:00:00.000Z",
        completed: true,
      },
    ];
    const mismatches = playbackProgressMismatchSample(entries, kevinEpisodes);
    assert.equal(mismatches.length, 1);
    assert.equal(mismatches[0]!.path, "orphan/path.mkv");
  });
});

describe("watched-flag-always-wins merge", () => {
  it("Plex watched upgrades local unwatched row", () => {
    const merged = mergePlaybackProgressRow(
      {
        root: 0,
        path: kevinEpisodes[0]!.path,
        positionSec: 0,
        durationSec: 1800,
        updatedAt: "2026-06-16T10:00:00.000Z",
      },
      {
        root: 0,
        path: kevinEpisodes[0]!.path,
        positionSec: 1800,
        durationSec: 1800,
        updatedAt: "2026-06-16T11:00:00.000Z",
        completed: true,
      }
    );
    assert.equal(merged.completed, true);
    assert.equal(merged.positionSec, 1800);
  });

  it("app watched stays watched when Plex import sends unwatched resume", () => {
    const merged = mergePlaybackProgressRow(
      {
        root: 0,
        path: kevinEpisodes[1]!.path,
        positionSec: 1800,
        durationSec: 1800,
        updatedAt: "2026-06-16T12:00:00.000Z",
        completed: true,
      },
      {
        root: 0,
        path: kevinEpisodes[1]!.path,
        positionSec: 120,
        durationSec: 1800,
        updatedAt: "2026-06-16T13:00:00.000Z",
        completed: false,
      }
    );
    assert.equal(merged.completed, true);
    assert.equal(merged.positionSec, 1800);
  });
});
