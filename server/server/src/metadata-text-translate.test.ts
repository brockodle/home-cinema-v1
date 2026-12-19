import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  googleTranslateConfigured,
  metadataMachineTranslateConfigured,
  metadataMachineTranslateProvider,
} from "./metadata-text-translate.js";

describe("metadata-text-translate", () => {
  it("prefers google over deepl when both configured", () => {
    const prevGoogle = process.env.GOOGLE_TRANSLATE_API_KEY;
    const prevDeepl = process.env.DEEPL_API_KEY;
    process.env.GOOGLE_TRANSLATE_API_KEY = "test-google";
    process.env.DEEPL_API_KEY = "test-deepl";
    try {
      assert.equal(googleTranslateConfigured(), true);
      assert.equal(metadataMachineTranslateConfigured(), true);
      assert.equal(metadataMachineTranslateProvider(), "google");
    } finally {
      if (prevGoogle === undefined) delete process.env.GOOGLE_TRANSLATE_API_KEY;
      else process.env.GOOGLE_TRANSLATE_API_KEY = prevGoogle;
      if (prevDeepl === undefined) delete process.env.DEEPL_API_KEY;
      else process.env.DEEPL_API_KEY = prevDeepl;
    }
  });
});
