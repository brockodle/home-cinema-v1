import assert from "node:assert/strict";
import { afterEach, describe, it } from "node:test";
import {
  mergeConfiguredMusicVideoLibraryIntoPendingRoots,
  normalizeSmbLibraryUrlForCompare,
  selectMusicVideoDiscoverRoots,
  libraryEntryMatchesConfiguredMusicVideoUrl,
} from "./library-music-video-env.js";

describe("smb-music-video-env", () => {
  const prev = process.env.SMB_MUSIC_VIDEOS_LIBRARY_URL;
  afterEach(() => {
    if (prev === undefined) delete process.env.SMB_MUSIC_VIDEOS_LIBRARY_URL;
    else process.env.SMB_MUSIC_VIDEOS_LIBRARY_URL = prev;
  });

  it("mergeConfiguredMusicVideoLibraryIntoPendingRoots appends when URL is new", () => {
    process.env.SMB_MUSIC_VIDEOS_LIBRARY_URL =
      "smb://nas/usbshare4/Music%20Videos";
    const out = mergeConfiguredMusicVideoLibraryIntoPendingRoots([
      { url: "smb://nas/usbshare4/Movies" },
    ]);
    assert.equal(out.length, 2);
    const mv = out.find((r) => r.url.toLowerCase().includes("music")) as
      | { url: string; libraryCategory?: string }
      | undefined;
    assert.equal(mv?.libraryCategory, "music_video");
  });

  it("merge upgrades an existing row to music_video", () => {
    process.env.SMB_MUSIC_VIDEOS_LIBRARY_URL = "smb://nas/share/Music Videos";
    const out = mergeConfiguredMusicVideoLibraryIntoPendingRoots([
      { url: "smb://nas/share/Music Videos", libraryCategory: "movie" },
    ]);
    assert.equal(out.length, 1);
    assert.equal(out[0]!.libraryCategory, "music_video");
  });

  it("libraryEntryMatchesConfiguredMusicVideoUrl normalizes trailing slash", () => {
    process.env.SMB_MUSIC_VIDEOS_LIBRARY_URL = "smb://h/s/Music Videos/";
    assert.ok(
      libraryEntryMatchesConfiguredMusicVideoUrl({
        url: "smb://h/s/Music Videos",
      })
    );
  });

  it("normalizeSmbLibraryUrlForCompare treats %20 and spaces as the same", () => {
    assert.equal(
      normalizeSmbLibraryUrlForCompare("smb://nas/usbshare4/Music%20Videos"),
      normalizeSmbLibraryUrlForCompare("smb://nas/usbshare4/Music Videos")
    );
  });

  it("selectMusicVideoDiscoverRoots does not fall back to all working roots", () => {
    process.env.SMB_MUSIC_VIDEOS_LIBRARY_URL =
      "smb://nas/usbshare4/Music%20Videos";
    const working = [
      { url: "smb://nas/usbshare4/Movies", libraryCategory: "movie" as const },
      { url: "smb://nas/vol1/Music/Music(FLAC)", libraryCategory: "music" as const },
    ];
    const sel = selectMusicVideoDiscoverRoots(working);
    assert.equal(sel.roots.length, 0);
    assert.ok(sel.scanWarning?.includes("did not match"));
  });

  it("selectMusicVideoDiscoverRoots returns configured MV root only", () => {
    process.env.SMB_MUSIC_VIDEOS_LIBRARY_URL =
      "smb://nas/usbshare4/Music Videos";
    const working = [
      { url: "smb://nas/usbshare4/Movies", libraryCategory: "movie" as const },
      {
        url: "smb://nas/usbshare4/Music Videos",
        libraryCategory: "music_video" as const,
      },
    ];
    const sel = selectMusicVideoDiscoverRoots(working);
    assert.equal(sel.roots.length, 1);
    assert.equal(sel.roots[0]!.libraryCategory, "music_video");
    assert.equal(sel.scanWarning, undefined);
  });
});
