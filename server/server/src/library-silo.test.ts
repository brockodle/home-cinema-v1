import assert from "node:assert/strict";
import { afterEach, describe, it } from "node:test";
import type { LibraryRootEntry } from "./library-config.js";
import { assignSiloCategory } from "./library-silo.js";

function entry(
  basePath: string,
  libraryCategory?: LibraryRootEntry["libraryCategory"]
): LibraryRootEntry {
  return {
    id: 1,
    label: "t",
    url: `smb://synoplexia.local/usbshare4${basePath}`,
    backend: "smb",
    root: { host: "synoplexia.local", share: "usbshare4", basePath },
    ...(libraryCategory != null ? { libraryCategory } : {}),
  };
}

describe("assignSiloCategory — Music Videos as library root", () => {
  const prevStrict = process.env.SMB_STRICT_MEDIA_SILOS;
  afterEach(() => {
    if (prevStrict === undefined) delete process.env.SMB_STRICT_MEDIA_SILOS;
    else process.env.SMB_STRICT_MEDIA_SILOS = prevStrict;
  });

  it("classifies video under /Music Videos base as music_video even when map says movie", () => {
    delete process.env.SMB_STRICT_MEDIA_SILOS;
    assert.equal(
      assignSiloCategory(entry("/Music Videos", "movie"), "Queen/foo.mkv", "foo.mkv"),
      "music_video"
    );
  });

  it("same with SMB_STRICT_MEDIA_SILOS=1", () => {
    process.env.SMB_STRICT_MEDIA_SILOS = "1";
    assert.equal(
      assignSiloCategory(entry("/Music Videos", "movie"), "Queen/foo.mkv", "foo.mkv"),
      "music_video"
    );
  });

  it("still classifies via relPath when root is a container share", () => {
    delete process.env.SMB_STRICT_MEDIA_SILOS;
    assert.equal(
      assignSiloCategory(entry("/Video", "movie"), "Music Videos/foo.mkv", "foo.mkv"),
      "music_video"
    );
  });

  it("with SMB_MUSIC_VIDEOS_LIBRARY_URL set, nested Music Videos under a movie root is not auto music_video", () => {
    delete process.env.SMB_STRICT_MEDIA_SILOS;
    process.env.SMB_MUSIC_VIDEOS_LIBRARY_URL =
      "smb://synoplexia.local/usbshare4/Music%20Videos";
    try {
      assert.equal(
        assignSiloCategory(entry("/Video", "movie"), "Music Videos/foo.mkv", "foo.mkv"),
        "movie"
      );
    } finally {
      delete process.env.SMB_MUSIC_VIDEOS_LIBRARY_URL;
    }
  });
});

describe("assignSiloCategory — audio only under music paths (non-strict)", () => {
  const prevStrict = process.env.SMB_STRICT_MEDIA_SILOS;
  afterEach(() => {
    if (prevStrict === undefined) delete process.env.SMB_STRICT_MEDIA_SILOS;
    else process.env.SMB_STRICT_MEDIA_SILOS = prevStrict;
  });

  it("skips audio under TV Shows on a generic share (not music silo)", () => {
    delete process.env.SMB_STRICT_MEDIA_SILOS;
    assert.equal(
      assignSiloCategory(
        entry("/Video", "movie"),
        "TV Shows/Angry Beavers/Season 1/theme.m4a",
        "theme.m4a"
      ),
      "skip"
    );
  });

  it("classifies audio under Music(FLAC) as music", () => {
    delete process.env.SMB_STRICT_MEDIA_SILOS;
    assert.equal(
      assignSiloCategory(
        entry("/Video", "movie"),
        "Music/Music(FLAC)/Artist/Album/track.flac",
        "track.flac"
      ),
      "music"
    );
  });

  it("classifies audio on a root tagged libraryCategory music without Music/ in relPath", () => {
    delete process.env.SMB_STRICT_MEDIA_SILOS;
    assert.equal(
      assignSiloCategory(
        entry("/Music", "music"),
        "Artist/Album/track.mp3",
        "track.mp3"
      ),
      "music"
    );
  });
});
