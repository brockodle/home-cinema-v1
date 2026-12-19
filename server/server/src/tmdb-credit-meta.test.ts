import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  tmdbCreditMetaFields,
  tmdbDirectors,
  tmdbImdbId,
  tmdbKeywords,
  tmdbStudios,
  tmdbWriters,
} from "./tmdb-client.js";

describe("tmdb credit / keyword helpers", () => {
  const movieDetail = {
    credits: {
      crew: [
        { name: "Jim Henson", job: "Director", department: "Directing" },
        { name: "Terry Jones", job: "Screenplay", department: "Writing" },
        { name: "Dennis Lee", job: "Story", department: "Writing" },
        { name: "Jim Henson", job: "Director", department: "Directing" },
        { name: "George Lucas", job: "Executive Producer", department: "Production" },
      ],
    },
    production_companies: [
      { name: "Henson Associates" },
      { name: "Lucasfilm Ltd." },
      { name: "" },
    ],
    keywords: {
      keywords: [
        { name: "maze" },
        { name: "puppet" },
        { name: "maze" },
        { name: "surrealism" },
      ],
    },
    external_ids: { imdb_id: "tt0091369" },
  };

  it("tmdbDirectors dedupes Director jobs", () => {
    assert.deepEqual(tmdbDirectors(movieDetail), ["Jim Henson"]);
  });

  it("tmdbWriters collects writing jobs", () => {
    assert.deepEqual(tmdbWriters(movieDetail), ["Terry Jones", "Dennis Lee"]);
  });

  it("tmdbStudios lists production companies", () => {
    assert.deepEqual(tmdbStudios(movieDetail), [
      "Henson Associates",
      "Lucasfilm Ltd.",
    ]);
  });

  it("tmdbKeywords reads movie keywords.keywords", () => {
    assert.deepEqual(tmdbKeywords(movieDetail), [
      "maze",
      "puppet",
      "surrealism",
    ]);
  });

  it("tmdbKeywords reads TV keywords.results", () => {
    assert.deepEqual(
      tmdbKeywords({
        keywords: { results: [{ name: "space" }, { name: "crew" }] },
      }),
      ["space", "crew"]
    );
  });

  it("tmdbImdbId validates tt ids", () => {
    assert.equal(tmdbImdbId(movieDetail), "tt0091369");
    assert.equal(tmdbImdbId({ external_ids: { imdb_id: "bad" } }), null);
  });

  it("tmdbCreditMetaFields nulls empty lists", () => {
    assert.deepEqual(tmdbCreditMetaFields({}), {
      directors: null,
      writers: null,
      studios: null,
      keywords: null,
      imdbId: null,
      tmdbCreditMetadataVersion: 1,
    });
    const packed = tmdbCreditMetaFields(movieDetail);
    assert.deepEqual(packed.directors, ["Jim Henson"]);
    assert.equal(packed.imdbId, "tt0091369");
  });
});
