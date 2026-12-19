import assert from "node:assert/strict";
import { describe, it, beforeEach } from "node:test";
import {
  _resetPlaybackSessionsForTest,
  endPlaybackSession,
  getBestPlaybackSession,
  listActivePlaybackSessions,
  livePlayheadForNowPlaying,
  upsertPlaybackSession,
  withLivePosition,
} from "./playback-sessions.js";

describe("playback-sessions", () => {
  beforeEach(() => {
    _resetPlaybackSessionsForTest();
  });

  it("tracks native desktop playback and prefers playing over paused", () => {
    upsertPlaybackSession({
      clientId: "desktop:a",
      deviceName: "desk-a",
      client: "desktop",
      root: 0,
      path: "Movies/Demo.mkv",
      title: "Demo",
      paused: true,
      playing: true,
    });
    upsertPlaybackSession({
      clientId: "desktop:b",
      deviceName: "desk-b",
      client: "desktop",
      root: 0,
      path: "TV/Show/S01E01.mkv",
      title: "Show",
      subtitle: "S01E01",
      paused: false,
      playing: true,
    });
    const best = getBestPlaybackSession();
    assert.equal(best?.clientId, "desktop:b");
    assert.equal(listActivePlaybackSessions().length, 2);
  });

  it("ends session on playing:false", () => {
    upsertPlaybackSession({
      clientId: "desktop:x",
      deviceName: "x",
      client: "desktop",
      root: 0,
      path: "Movies/X.mkv",
      playing: true,
    });
    assert.equal(listActivePlaybackSessions().length, 1);
    endPlaybackSession("desktop:x");
    assert.equal(listActivePlaybackSessions().length, 0);
  });

  it("skips music when a video session exists", () => {
    upsertPlaybackSession({
      clientId: "m",
      deviceName: "desk",
      client: "desktop",
      root: 0,
      path: "Music/Album/track.flac",
      contentType: "music",
      playing: true,
    });
    upsertPlaybackSession({
      clientId: "v",
      deviceName: "desk",
      client: "desktop",
      root: 0,
      path: "Movies/Film.mkv",
      contentType: "movie",
      playing: true,
      paused: true,
    });
    assert.equal(getBestPlaybackSession()?.clientId, "v");
  });

  it("prefers music over games when no video", () => {
    upsertPlaybackSession({
      clientId: "g",
      deviceName: "desk",
      client: "desktop",
      root: 0,
      path: "steam:730",
      title: "Counter-Strike",
      contentType: "game",
      playing: true,
    });
    upsertPlaybackSession({
      clientId: "m",
      deviceName: "desk",
      client: "desktop",
      root: 0,
      path: "Music/Album/track.flac",
      contentType: "music",
      playing: true,
    });
    assert.equal(getBestPlaybackSession()?.clientId, "m");
  });

  it("extrapolates live position while playing", async () => {
    upsertPlaybackSession({
      clientId: "desktop:live",
      deviceName: "desk",
      client: "desktop",
      root: 0,
      path: "Movies/Film.mkv",
      contentType: "movie",
      positionSec: 100,
      durationSec: 1000,
      paused: false,
      playing: true,
    });
    await new Promise((r) => setTimeout(r, 50));
    const best = getBestPlaybackSession();
    assert.ok(best);
    assert.ok((best!.positionSec ?? 0) >= 100);
    assert.ok((best!.positionSec ?? 0) < 102);
    assert.ok(best!.positionMeasuredAt);
  });

  it("does not add elapsed time twice on an already-live session", () => {
    const now = Date.parse("2026-08-18T03:00:05.000Z");
    const measuredAt = "2026-08-18T03:00:02.000Z";
    const raw = {
      sessionId: "np_1",
      clientId: "desktop:live",
      deviceName: "desk",
      client: "desktop" as const,
      root: 0,
      path: "Movies/Film.mkv",
      title: "Film",
      subtitle: null,
      posterUrl: null,
      positionSec: 100,
      durationSec: 1000,
      paused: false,
      playing: true,
      updatedAt: measuredAt,
      measuredAt,
      contentType: "movie" as const,
    };
    const once = withLivePosition(raw, now);
    const twice = withLivePosition(once, now);
    assert.equal(once.positionSec, 103);
    assert.equal(twice.positionSec, 103);
  });

  it("does not extrapolate while paused", async () => {
    upsertPlaybackSession({
      clientId: "desktop:paused",
      deviceName: "desk",
      client: "desktop",
      root: 0,
      path: "Movies/Film.mkv",
      contentType: "movie",
      positionSec: 50,
      durationSec: 1000,
      paused: true,
      playing: true,
    });
    await new Promise((r) => setTimeout(r, 40));
    const best = getBestPlaybackSession();
    assert.equal(best?.positionSec, 50);
  });

  it("infers paused when media heartbeats go stale", () => {
    const updatedAt = "2026-08-18T03:00:00.000Z";
    const now = Date.parse("2026-08-18T03:00:10.000Z"); // 10s > 6s grace
    const raw = {
      sessionId: "music_1",
      clientId: "rn:music",
      deviceName: "Home Cinema RN",
      client: "desktop" as const,
      root: 10,
      path: "Clark/Album/01 Track.flac",
      title: "Track",
      subtitle: "Clark",
      posterUrl: null,
      positionSec: 18,
      durationSec: 144,
      paused: false,
      playing: true,
      updatedAt,
      measuredAt: updatedAt,
      contentType: "music" as const,
    };
    const live = withLivePosition(raw, now);
    assert.equal(live.paused, true);
    assert.equal(live.positionSec, 18);
  });

  it("uses the client playhead even when resume storage snapped to duration", () => {
    const live = livePlayheadForNowPlaying(842, 2764, {
      positionSec: 2764,
      durationSec: 2764,
    });
    assert.equal(live.positionSec, 842);
    assert.equal(live.durationSec, 2764);
  });

  it("does not let a collapsed 0:00 sample rewind the same file", () => {
    upsertPlaybackSession({
      clientId: "desktop:a",
      path: "Star Trek/S03E16.mkv",
      playing: true,
      paused: false,
      positionSec: 51,
      durationSec: 2764,
    });
    upsertPlaybackSession({
      clientId: "desktop:a",
      path: "Star Trek/S03E16.mkv",
      playing: true,
      paused: false,
      positionSec: 0,
      durationSec: 2764,
    });
    assert.equal(getBestPlaybackSession()?.positionSec, 51);
  });

  it("registers a live heartbeat from client metadata without catalog sqlite", () => {
    const s = upsertPlaybackSession({
      clientId: "desktop:np",
      path: "Star Trek The Next Generation/Season 3/S03E16.mkv",
      title: "Star Trek The Next Generation",
      subtitle: "S03E16 · The Offspring",
      contentType: "tv",
      playing: true,
      positionSec: 1601,
      durationSec: 2704,
    });
    assert.equal(s?.title, "Star Trek The Next Generation");
    assert.equal(getBestPlaybackSession()?.clientId, "desktop:np");
    assert.equal(getBestPlaybackSession()?.subtitle, "S03E16 · The Offspring");
  });

  it("drops previous episode metadata when the library path changes", () => {
    upsertPlaybackSession({
      clientId: "desktop:a",
      path: "Show/S03E16.mkv",
      title: "Show",
      subtitle: "S03E16 · The Offspring",
      contentType: "tv",
      playing: true,
    });
    upsertPlaybackSession({
      clientId: "desktop:a",
      path: "Show/S03E17.mkv",
      title: "Show",
      subtitle: "S03E17 · Sins of the Father",
      contentType: "tv",
      playing: true,
    });
    const best = getBestPlaybackSession();
    assert.equal(best?.path, "Show/S03E17.mkv");
    assert.equal(best?.subtitle, "S03E17 · Sins of the Father");
    assert.equal(best?.episodeTitle, null);
  });
});
