import assert from "node:assert/strict";
import { afterEach, describe, it } from "node:test";
import {
  beginMetadataApplyMutation,
  endMetadataApplyMutation,
  getMetadataApplyMutationDepth,
  registerUserCatalogSessionBeginHook,
} from "./metadata-apply-active.js";

describe("metadata apply session", () => {
  afterEach(() => {
    while (getMetadataApplyMutationDepth() > 0) {
      endMetadataApplyMutation();
    }
  });

  it("preempt hook runs only for the first concurrent user session", () => {
    let preemptCount = 0;
    registerUserCatalogSessionBeginHook(() => {
      preemptCount++;
    });

    beginMetadataApplyMutation();
    assert.equal(preemptCount, 1);
    assert.equal(getMetadataApplyMutationDepth(), 1);

    beginMetadataApplyMutation();
    assert.equal(preemptCount, 1);
    assert.equal(getMetadataApplyMutationDepth(), 2);

    endMetadataApplyMutation();
    beginMetadataApplyMutation();
    assert.equal(preemptCount, 1);

    endMetadataApplyMutation();
    endMetadataApplyMutation();
    assert.equal(getMetadataApplyMutationDepth(), 0);

    beginMetadataApplyMutation();
    assert.equal(preemptCount, 2);
    endMetadataApplyMutation();
  });
});
