import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  catalogPathUnderScopePrefix,
  normalizeScopePrefix,
} from "./library-catalog.js";
import {
  musicArtistFolderPrefixFromPath,
  stripRedundantRootScopePrefix,
} from "./library-path-hints.js";

describe("scoped incremental prefix helpers", () => {
  it("normalizeScopePrefix trims slashes and rejects traversal", () => {
    assert.equal(normalizeScopePrefix("Music/Artist A/"), "Music/Artist A");
    assert.throws(() => normalizeScopePrefix("../evil"), /scope|relative/i);
  });

  it("catalogPathUnderScopePrefix matches folder and descendants", () => {
    const prefix = "Music(FLAC)/Beatles";
    assert.equal(
      catalogPathUnderScopePrefix("Music(FLAC)/Beatles", prefix),
      true
    );
    assert.equal(
      catalogPathUnderScopePrefix(
        "Music(FLAC)/Beatles/Abbey Road/01.flac",
        prefix
      ),
      true
    );
    assert.equal(
      catalogPathUnderScopePrefix("Music(FLAC)/Other/01.flac", prefix),
      false
    );
  });

  it("musicArtistFolderPrefixFromPath uses deepest music silo and artist folder", () => {
    assert.equal(
      musicArtistFolderPrefixFromPath(
        "Music/Music(FLAC)/Flying Lotus/Cosmogramma/01.flac"
      ),
      "Music/Music(FLAC)/Flying Lotus"
    );
    assert.equal(
      musicArtistFolderPrefixFromPath("Aaron Spectre/Jungle Boots/track.flac"),
      "Aaron Spectre"
    );
  });

  it("stripRedundantRootScopePrefix removes silo duplicated by root base", () => {
    assert.equal(
      stripRedundantRootScopePrefix(
        "/mnt/media/movies/vol1/Music/Music(FLAC)",
        "Music(FLAC)/Beatles"
      ),
      "Beatles"
    );
    assert.equal(
      stripRedundantRootScopePrefix(
        "/mnt/media/movies/vol1/Music/Music(FLAC)",
        "Beatles"
      ),
      "Beatles"
    );
  });
});
