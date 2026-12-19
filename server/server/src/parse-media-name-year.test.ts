import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  extractLooseYearFromTitle,
  stripLooseYearFromTitle,
  tvShowSearchQueryFromTitle,
} from "./parse-media-name.js";

describe("TV/movie year in parentheses", () => {
  it("extracts year from trailing parens", () => {
    assert.equal(extractLooseYearFromTitle("Hoppity Hooper (1964)"), 1964);
  });

  it("strips year parens for provider search query", () => {
    assert.equal(tvShowSearchQueryFromTitle("Hoppity Hooper (1964)"), "Hoppity Hooper");
    assert.equal(stripLooseYearFromTitle("Hoppity Hooper (1964)"), "Hoppity Hooper");
  });

  it("extracts year from mid-title parens when present", () => {
    assert.equal(extractLooseYearFromTitle("Some Show (US) (2005)"), 2005);
    assert.equal(stripLooseYearFromTitle("Some Show (US) (2005)"), "Some Show (US)");
  });
});
