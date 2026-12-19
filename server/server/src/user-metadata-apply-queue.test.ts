import assert from "node:assert/strict";
import { afterEach, describe, it } from "node:test";
import {
  enqueueUserMetadataApply,
  getUserMetadataApplyQueueStats,
  resetUserMetadataApplyQueueForTests,
} from "./user-metadata-apply-queue.js";

describe("UserMetadataApplyQueue", () => {
  afterEach(() => {
    resetUserMetadataApplyQueueForTests();
  });

  it("serializes three jobs FIFO with concurrency 1", async () => {
    const order: string[] = [];
    let active = 0;
    let maxActive = 0;

    const mkJob = (id: string, ms: number) =>
      enqueueUserMetadataApply(id, async () => {
        active++;
        maxActive = Math.max(maxActive, active);
        order.push(`start:${id}`);
        await new Promise<void>((r) => setTimeout(r, ms));
        order.push(`end:${id}`);
        active--;
        return id;
      });

    const p1 = mkJob("a", 30);
    const p2 = mkJob("b", 10);
    const p3 = mkJob("c", 10);

    const statsMid = getUserMetadataApplyQueueStats();
    assert.ok(statsMid.userApplyQueueDepth >= 1);

    const results = await Promise.all([p1, p2, p3]);
    assert.deepEqual(results, ["a", "b", "c"]);
    assert.equal(maxActive, 1);
    assert.deepEqual(order, [
      "start:a",
      "end:a",
      "start:b",
      "end:b",
      "start:c",
      "end:c",
    ]);
    assert.equal(getUserMetadataApplyQueueStats().userApplyQueueDepth, 0);
  });

  it("priority enqueue runs newer job before older queued jobs", async () => {
    const order: string[] = [];
    let releaseFirst: () => void = () => {};
    const firstGate = new Promise<void>((resolve) => {
      releaseFirst = resolve;
    });

    const first = enqueueUserMetadataApply("first", async () => {
      order.push("start:first");
      await firstGate;
      order.push("end:first");
      return "first";
    });

    await new Promise<void>((r) => setTimeout(r, 10));

    const second = enqueueUserMetadataApply(
      "second",
      async () => {
        order.push("start:second");
        order.push("end:second");
        return "second";
      },
      { priority: true }
    );

    releaseFirst();
    const results = await Promise.all([first, second]);
    assert.deepEqual(results, ["first", "second"]);
    assert.deepEqual(order, [
      "start:first",
      "end:first",
      "start:second",
      "end:second",
    ]);
  });
});
