import assert from "node:assert/strict";
import { describe, it, beforeEach } from "node:test";
import {
  _resetPlaybackSessionsForTest,
  upsertPlaybackSession,
  withLivePosition,
} from "./playback-sessions.js";
import {
  ENDING_REMAINING_SEC,
  feedFromSession,
  getHomeCinemaNowPlayingFeed,
  nowPlayingItemFromSession,
  pickLiveProgress,
  transportState,
} from "./now-playing-feed.js";
import type { PlaybackSession } from "./playback-sessions.js";

function session(partial: Partial<PlaybackSession>): PlaybackSession {
  return {
    sessionId: "np_1",
    clientId: "desktop:test",
    deviceName: "Home Cinema",
    client: "desktop",
    root: 6,
    path: "Doctor Who (2005)/Series 12/S12E06.mkv",
    title: "Doctor Who (2005)",
    subtitle: "S12E06 · Praxeus",
    posterUrl: "https://example/poster.jpg",
    positionSec: 270,
    durationSec: 3124,
    paused: false,
    playing: true,
    updatedAt: new Date().toISOString(),
    measuredAt: new Date().toISOString(),
    contentType: "tv",
    seriesTitle: "Doctor Who (2005)",
    episodeTitle: "Praxeus",
    seasonNumber: 12,
    episodeNumber: 6,
    overview: "Show overview",
    episodeOverview: "The Doctor investigates a mysterious plague.",
    year: 2020,
    tmdbId: 57243,
    ...partial,
  };
}

describe("Home Cinema now-playing feed", () => {
  beforeEach(() => {
    _resetPlaybackSessionsForTest();
  });

  it("maps TV catalog fields like a Jellyfin Episode item", () => {
    const item = nowPlayingItemFromSession(session({}));
    assert.equal(item.Type, "Episode");
    assert.equal(item.Name, "Praxeus");
    assert.equal(item.SeriesName, "Doctor Who (2005)");
    assert.equal(item.ParentIndexNumber, 12);
    assert.equal(item.IndexNumber, 6);
    assert.equal(item.Overview, "The Doctor investigates a mysterious plague.");
    assert.equal(item.ProviderIds?.Tmdb, "57243");
    assert.equal(item.ImageUrl, "https://example/poster.jpg");
    assert.equal(item.RunTimeTicks, 3124 * 10_000_000);
  });

  it("prefers the library path episode over stale catalog fields", () => {
    const item = nowPlayingItemFromSession(
      session({
        path: "Star Trek The Next Generation/Season 3/S03E17.mkv",
        subtitle: "S03E17 · Sins of the Father",
        episodeTitle: "The Offspring",
        episodeNumber: 16,
        seasonNumber: 3,
        episodeOverview: "Data becomes a father.",
      })
    );
    assert.equal(item.IndexNumber, 17);
    assert.equal(item.ParentIndexNumber, 3);
    assert.equal(item.Name, "Sins of the Father");
    assert.equal(item.Overview, null);
    assert.equal(item.EpisodeStillUrl, null);
  });

  it("maps movies and music", () => {
    const movie = nowPlayingItemFromSession(
      session({
        contentType: "movie",
        path: "Dune/Dune (2021).mkv",
        title: "Dune",
        seriesTitle: null,
        episodeTitle: null,
        seasonNumber: null,
        episodeNumber: null,
        subtitle: null,
      })
    );
    assert.equal(movie.Type, "Movie");
    assert.equal(movie.Name, "Dune");

    const music = nowPlayingItemFromSession(
      session({
        contentType: "music",
        title: "Track",
        subtitle: "Artist · Album",
        seriesTitle: null,
        episodeTitle: null,
      })
    );
    assert.equal(music.Type, "Audio");
    assert.equal(music.Name, "Track");
    assert.equal(music.AlbumArtist, "Artist");
    assert.equal(music.Album, "Album");
  });

  it("marks ending when remaining time is within 2 minutes", () => {
    const ending = session({
      positionSec: 3124 - (ENDING_REMAINING_SEC - 10),
      durationSec: 3124,
      paused: false,
      playing: true,
    });
    assert.equal(transportState(ending), "ending");
    assert.equal(transportState(session({ paused: true })), "paused");
    assert.equal(transportState(session({ playing: false })), "idle");
  });

  it("does not double-count elapsed time after listActive already live-adjusted", () => {
    const now = Date.parse("2026-08-18T03:00:05.000Z");
    const measuredAt = "2026-08-18T03:00:02.000Z";
    const live = withLivePosition(
      session({
        positionSec: 90,
        durationSec: 600,
        paused: false,
        playing: true,
        measuredAt,
        updatedAt: measuredAt,
      }),
      now
    );
    const origNow = Date.now;
    Date.now = () => now;
    try {
      const feed = feedFromSession(live);
      assert.equal(feed.PlayState.PositionTicks, 93 * 10_000_000);
    } finally {
      Date.now = origNow;
    }
  });

  it("builds an active feed with playhead ticks", () => {
    const feed = feedFromSession(
      session({ positionSec: 90, durationSec: 600, paused: true, playing: true })
    );
    assert.equal(feed.active, true);
    assert.equal(feed.state, "paused");
    assert.equal(feed.NowPlayingItem?.SeriesName, "Doctor Who (2005)");
    assert.equal(feed.NowPlayingItem?.Name, "Praxeus");
    assert.equal(feed.PlayState.PositionTicks, 90 * 10_000_000);
    assert.equal(feed.remainingSec, 510);
  });

  it("keeps last-watched metadata when explicitly mapping an idle session", () => {
    const feed = feedFromSession(session({ playing: false, paused: true }), { idle: true });
    assert.equal(feed.active, false);
    assert.equal(feed.state, "idle");
    assert.equal(feed.NowPlayingItem?.SeriesName, "Doctor Who (2005)");
    assert.equal(feed.NowPlayingItem?.ParentIndexNumber, 12);
  });

  it("does not invent a playhead from resume progress when no session exists", async () => {
    const feed = await getHomeCinemaNowPlayingFeed();
    assert.equal(feed.active, false);
    assert.equal(feed.state, "idle");
    assert.equal(feed.PlayState.PositionTicks, null);
  });

  it("ignores bulk same-timestamp progress as live", () => {
    const at = new Date().toISOString();
    assert.equal(
      pickLiveProgress([
        { root: 3, path: "Batman Begins/Batman Begins (2005).mkv", positionSec: 40, updatedAt: at },
        { root: 6, path: "Doctor Who (2005)/Series 12/S12E06.mkv", positionSec: 270, updatedAt: at },
      ]),
      null
    );
  });

  it("prefers an in-memory live session over progress", () => {
    upsertPlaybackSession({
      clientId: "desktop:live",
      path: "Andor/S01E04.mkv",
      title: "Andor",
      playing: true,
      paused: false,
      contentType: "tv",
      positionSec: 12,
      durationSec: 3000,
    });
    const item = nowPlayingItemFromSession(
      session({
        title: "Andor",
        seriesTitle: "Andor",
        episodeTitle: "Aldhani",
        path: "Andor/S01E04.mkv",
        seasonNumber: 1,
        episodeNumber: 4,
      })
    );
    assert.equal(item.SeriesName, "Andor");
    assert.equal(item.Name, "Aldhani");
  });
});
