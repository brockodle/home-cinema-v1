import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { castProgressCompleted } from "./cast-progress.js";

describe("castProgressCompleted", () => {
  it("marks completed at 92% like local player", () => {
    assert.equal(castProgressCompleted(920, 1000), true);
    assert.equal(castProgressCompleted(910, 1000), false);
  });

  it("honors explicit completed flag", () => {
    assert.equal(castProgressCompleted(1, 100, true), true);
  });

  it("does not auto-complete short media", () => {
    assert.equal(castProgressCompleted(9, 10), false);
  });
});
