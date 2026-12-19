import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  truncateWikidataBio,
  wikidataDescriptionFromEntityJson,
  wikidataEnWikiTitleFromEntityJson,
  WIKIDATA_BIO_MAX_CHARS,
  WIKIPEDIA_BIO_MAX_CHARS,
  wikipediaExtractFromSummaryJson,
} from "./wikidata-client.js";

describe("wikidata client", () => {
  it("wikidataDescriptionFromEntityJson prefers English", () => {
    const desc = wikidataDescriptionFromEntityJson(
      {
        entities: {
          Q42: {
            descriptions: {
              en: { value: "English writer and humorist" },
              de: { value: "britischer Schriftsteller" },
            },
          },
        },
      },
      "Q42"
    );
    assert.equal(desc, "English writer and humorist");
  });

  it("truncateWikidataBio caps length", () => {
    const long = "word ".repeat(200).trim();
    const out = truncateWikidataBio(long, 80);
    assert.ok(out.length <= 84);
    assert.ok(out.endsWith("…"));
  });

  it("truncateWikidataBio leaves short text unchanged", () => {
    const s = "Short bio.";
    assert.equal(truncateWikidataBio(s), s);
    assert.equal(WIKIDATA_BIO_MAX_CHARS, 500);
  });

  it("wikidataEnWikiTitleFromEntityJson reads enwiki sitelink", () => {
    const title = wikidataEnWikiTitleFromEntityJson(
      {
        entities: {
          Q83495: {
            sitelinks: {
              enwiki: { title: "Weird Al Yankovic" },
            },
          },
        },
      },
      "Q83495"
    );
    assert.equal(title, "Weird Al Yankovic");
  });

  it("wikipediaExtractFromSummaryJson returns extract text", () => {
    const extract = wikipediaExtractFromSummaryJson({
      extract:
        "Alfred Matthew Yankovic is an American comedy musician. He is known for humorous songs.",
    });
    assert.ok(extract?.includes("comedy musician"));
  });

  it("truncateWikidataBio supports longer Wikipedia bios", () => {
    const long = "sentence. ".repeat(300).trim();
    const out = truncateWikidataBio(long, WIKIPEDIA_BIO_MAX_CHARS);
    assert.ok(out.length <= WIKIPEDIA_BIO_MAX_CHARS + 4);
  });
});
