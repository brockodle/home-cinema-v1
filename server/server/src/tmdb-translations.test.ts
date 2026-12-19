import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  mapTmdbEnglishDataToFields,
  pickEnglishTranslationRow,
} from "./tmdb-translations.js";

describe("tmdb-translations", () => {
  it("pickEnglishTranslationRow prefers iso_639_1 en", () => {
    const data = pickEnglishTranslationRow([
      { iso_639_1: "ja", data: { title: "日本" } },
      { iso_639_1: "en", data: { title: "English title" } },
      { iso_3166_1: "US", data: { title: "US title" } },
    ]);
    assert.equal(data?.title, "English title");
  });

  it("pickEnglishTranslationRow falls back to US region", () => {
    const data = pickEnglishTranslationRow([
      { iso_639_1: "ja", data: { title: "日本" } },
      { iso_3166_1: "US", data: { title: "US title" } },
    ]);
    assert.equal(data?.title, "US title");
  });

  it("mapTmdbEnglishDataToFields maps movie fields when different", () => {
    const out = mapTmdbEnglishDataToFields(
      {
        title: "Matrix",
        overview: "English overview",
        tagline: "Welcome",
      },
      "movie",
      { title: "マトリックス", overview: "日本語" }
    );
    assert.equal(out.title, "Matrix");
    assert.equal(out.overview, "English overview");
    assert.equal(out.tagline, "Welcome");
  });

  it("mapTmdbEnglishDataToFields skips noop movie title", () => {
    const out = mapTmdbEnglishDataToFields(
      { title: "Same" },
      "movie",
      { title: "Same" }
    );
    assert.equal(out.title, undefined);
  });

  it("mapTmdbEnglishDataToFields maps tv episode name and overview", () => {
    const out = mapTmdbEnglishDataToFields(
      { name: "Pilot", overview: "Episode in English" },
      "tv_episode",
      { episodeTitle: "パイロット", episodeOverview: "日本語" }
    );
    assert.equal(out.episodeTitle, "Pilot");
    assert.equal(out.episodeOverview, "Episode in English");
  });
});
