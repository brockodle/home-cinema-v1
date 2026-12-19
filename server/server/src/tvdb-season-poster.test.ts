import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  seasonArtworksFromExtended,
  seasonPosterUrlFromExtended,
  tvdbOfficialSeasonRows,
  tvdbSeasonEntryTypeId,
} from "./tvdb-client.js";

describe("tvdbOfficialSeasonRows", () => {
  it("accepts v4 season type objects and prefers aired order", () => {
    const rows = tvdbOfficialSeasonRows([
      { id: 1, number: 2, type: { id: 2, name: "DVD Order" } },
      { id: 2, number: 2, type: { id: 1, name: "Aired Order" } },
      { id: 3, number: 1, type: { id: 1, name: "Aired Order" } },
    ]);
    assert.equal(rows.length, 2);
    assert.equal(Math.floor(Number(rows[0]!.number)), 1);
    assert.equal(rows[0]!.id, 3);
    assert.equal(Math.floor(Number(rows[1]!.number)), 2);
    assert.equal(rows[1]!.id, 2);
    assert.equal(tvdbSeasonEntryTypeId(rows[1]), 1);
  });
});

describe("seasonPosterUrlFromExtended", () => {
  it("reads artwork array from season extended (v4 field name)", () => {
    const payload = {
      data: {
        number: 1,
        artwork: [
          {
            type: 7,
            score: 10,
            image: "/banners/seasons/80168-1-1.jpg",
          },
        ],
      },
    };
    assert.deepEqual(seasonArtworksFromExtended(payload.data), payload.data.artwork);
    assert.equal(
      seasonPosterUrlFromExtended(payload),
      "https://artworks.thetvdb.com/banners/seasons/80168-1-1.jpg"
    );
  });

  it("falls back to season record image when artwork array is empty", () => {
    const payload = {
      data: {
        number: 2,
        artwork: [],
        image: "graphical/abc123.jpg",
      },
    };
    assert.equal(
      seasonPosterUrlFromExtended(payload),
      "https://artworks.thetvdb.com/graphical/abc123.jpg"
    );
  });

  it("accepts legacy artworks plural on season records", () => {
    const payload = {
      data: {
        artworks: [
          { type: 6, score: 5, image: "/banners/seasons/80168-2-0.jpg" },
        ],
      },
    };
    assert.equal(
      seasonPosterUrlFromExtended(payload),
      "https://artworks.thetvdb.com/banners/seasons/80168-2-0.jpg"
    );
  });
});
