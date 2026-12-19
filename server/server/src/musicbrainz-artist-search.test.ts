import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  buildMusicBrainzArtistSearchQueries,
  musicArtistNameSimilarity,
} from "./musicbrainz-client.js";

describe("musicBrainz artist search helpers", () => {
  it("buildMusicBrainzArtistSearchQueries includes The-prefix and alias variants", () => {
    const q = buildMusicBrainzArtistSearchQueries("The Black Eyed Peas");
    assert.ok(q.some((line) => line.includes("Black Eyed Peas")));
    assert.ok(q.some((line) => line.startsWith('alias:"')));
  });

  it("buildMusicBrainzArtistSearchQueries includes stripped collaboration variant", () => {
    const q = buildMusicBrainzArtistSearchQueries("Bong-Ra feat Crispin");
    assert.ok(q.some((line) => line === 'artist:"Bong-Ra"'));
  });

  it("musicArtistNameSimilarity matches Bow wow to Bow Wow", () => {
    const score = musicArtistNameSimilarity("Bow wow", "Bow Wow");
    assert.ok(score >= 0.9);
  });

  it("musicArtistNameSimilarity matches Black Sheep loosely", () => {
    const score = musicArtistNameSimilarity("Black Sheep", "Black Sheep");
    assert.equal(score, 1);
  });
});
