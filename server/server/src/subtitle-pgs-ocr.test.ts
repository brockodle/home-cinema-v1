import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { pgsripLanguageFlag } from "./subtitle-pgs-ocr.js";

describe("pgsripLanguageFlag", () => {
  it("maps common ISO tags", () => {
    assert.equal(pgsripLanguageFlag("eng"), "en");
    assert.equal(pgsripLanguageFlag("deu"), "de");
    assert.equal(pgsripLanguageFlag("jpn"), "ja");
    assert.equal(pgsripLanguageFlag("und"), null);
    assert.equal(pgsripLanguageFlag(""), null);
  });
});
