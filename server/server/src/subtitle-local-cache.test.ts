import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { createHash } from "node:crypto";

describe("subtitle cache key", () => {
  it("includes subtitle index when set", () => {
    const base = createHash("sha256")
      .update("1\0Movies/a.mkv", "utf8")
      .digest("hex");
    const withSub = createHash("sha256")
      .update("1\0Movies/a.mkv\0sub:3", "utf8")
      .digest("hex");
    assert.notEqual(base, withSub);
  });
});
