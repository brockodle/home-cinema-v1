import assert from "node:assert/strict";
import { afterEach, describe, it } from "node:test";
import {
  abortCatalogMutationsForUserCancel,
  getCatalogMutationQueueStats,
  preemptBackgroundCatalogMutationsForInteractive,
  preemptCatalogMutationsForUserMetadataApply,
  requestUserCatalogCancel,
  resetCatalogMutationQueueForTests,
  runCatalogMutation,
} from "./library-catalog.js";

describe("catalog mutation coalesce", () => {
  afterEach(() => {
    resetCatalogMutationQueueForTests();
  });

  it("coalesces pending background reconcile jobs to one queued entry", async () => {
    let releaseSlow: () => void = () => {};
    const slowGate = new Promise<void>((resolve) => {
      releaseSlow = resolve;
    });

    const slow = runCatalogMutation(async () => {
      await slowGate;
      return { tag: "slow" };
    }, "background", "reconcile");

    await new Promise<void>((r) => setTimeout(r, 20));
    assert.equal(getCatalogMutationQueueStats().mutationPumpRunning, true);

    const coalesced: unknown[] = [];
    for (let i = 0; i < 10; i++) {
      coalesced.push(
        await runCatalogMutation(async () => ({ tag: `extra-${i}` }), "background", "reconcile")
      );
    }

    const stats = getCatalogMutationQueueStats();
    assert.equal(stats.mutationQueueLength, 0);
    assert.ok(stats.deferredBackgroundKinds.includes("reconcile"));

    for (const r of coalesced) {
      assert.equal((r as { coalesced?: boolean }).coalesced, true);
    }

    releaseSlow();
    const slowResult = await slow;
    assert.deepEqual(slowResult, { tag: "slow" });

    await new Promise<void>((r) => setTimeout(r, 30));
    const after = getCatalogMutationQueueStats();
    assert.equal(after.mutationPumpRunning, false);
    assert.equal(after.mutationQueueLength, 0);
    assert.equal(after.deferredBackgroundKinds.length, 0);
  });

  it("interactive job preempts queued background mutations", async () => {
    let releaseInteractive: () => void = () => {};
    const interactiveGate = new Promise<void>((resolve) => {
      releaseInteractive = resolve;
    });

    const interactive = runCatalogMutation(async () => {
      await interactiveGate;
      return { tag: "interactive" };
    }, "interactive", "generic");

    await new Promise<void>((r) => setTimeout(r, 20));

    const pending = runCatalogMutation(
      async () => ({ tag: "bg" }),
      "background",
      "generic"
    );

    preemptBackgroundCatalogMutationsForInteractive();

    await assert.rejects(
      () => pending,
      (e: unknown) =>
        e instanceof Error && e.message === "catalog_preempted"
    );

    releaseInteractive();
    const interactiveResult = await interactive;
    assert.deepEqual(interactiveResult, { tag: "interactive" });
    assert.equal(getCatalogMutationQueueStats().mutationQueueLength, 0);
  });

  it("preempt defers queued background reconcile with coalesced result", async () => {
    let releaseInteractive: () => void = () => {};
    const interactiveGate = new Promise<void>((resolve) => {
      releaseInteractive = resolve;
    });

    const interactive = runCatalogMutation(async () => {
      await interactiveGate;
      return { tag: "interactive" };
    }, "interactive", "generic");

    await new Promise<void>((r) => setTimeout(r, 20));

    const pending = runCatalogMutation(
      async () => ({ tag: "reconcile" }),
      "background",
      "reconcile"
    );

    preemptBackgroundCatalogMutationsForInteractive();

    const bgResult = await pending;
    assert.equal((bgResult as { coalesced?: boolean }).coalesced, true);

    releaseInteractive();
    await interactive;
  });

  it("user metadata preempt cancels in-flight category metadata refresh", async () => {
    let releaseCategory: () => void = () => {};
    const categoryGate = new Promise<void>((resolve) => {
      releaseCategory = resolve;
    });

    const categoryRefresh = runCatalogMutation(
      async () => {
        await categoryGate;
        return { tag: "category" };
      },
      "interactive",
      "category_metadata_refresh"
    );

    await new Promise<void>((r) => setTimeout(r, 20));

    const pendingPatch = runCatalogMutation(
      async () => ({ tag: "patch" }),
      "interactive",
      "generic"
    );

    preemptCatalogMutationsForUserMetadataApply();

    releaseCategory();
    await assert.rejects(
      () => categoryRefresh,
      (e: unknown) =>
        e instanceof Error && e.message === "catalog_preempted"
    );

    const patchResult = await pendingPatch;
    assert.deepEqual(patchResult, { tag: "patch" });
  });

  it("preempt drops background jobs but keeps queued interactive mutations", async () => {
    let releasePump: () => void = () => {};
    const pumpGate = new Promise<void>((resolve) => {
      releasePump = resolve;
    });

    const running = runCatalogMutation(async () => {
      await pumpGate;
      return { tag: "running" };
    }, "interactive", "generic");

    await new Promise<void>((r) => setTimeout(r, 20));

    const pendingInteractive = runCatalogMutation(
      async () => ({ tag: "patch" }),
      "interactive",
      "generic"
    );
    const pendingBackground = runCatalogMutation(
      async () => ({ tag: "bg" }),
      "background",
      "generic"
    );

    preemptBackgroundCatalogMutationsForInteractive();

    await assert.rejects(
      () => pendingBackground,
      (e: unknown) =>
        e instanceof Error && e.message === "catalog_preempted"
    );

    releasePump();
    await running;
    const patchResult = await pendingInteractive;
    assert.deepEqual(patchResult, { tag: "patch" });
  });

  it("reconcile returns skippedForUserApplyQueue when background user apply queue is busy", async () => {
    const { resetUserMetadataApplyQueueForTests, enqueueUserMetadataApply } =
      await import("./user-metadata-apply-queue.js");
    resetUserMetadataApplyQueueForTests();
    let release: () => void = () => {};
    const gate = new Promise<void>((resolve) => {
      release = resolve;
    });
    const busy = enqueueUserMetadataApply("blocker", async () => {
      await gate;
      return true;
    });
    await new Promise<void>((r) => setTimeout(r, 10));
    const { reconcileLibraryCatalog } = await import("./library-catalog.js");
    const result = await reconcileLibraryCatalog(
      { listDirectory: async () => [] } as never,
      []
    );
    assert.equal(result.skippedForUserApplyQueue, true);
    assert.equal(result.noop, true);
    release();
    await busy;
    resetUserMetadataApplyQueueForTests();
  });

  it("interactive reconcile inside beginMetadataApplyMutation returns payload", async () => {
    const { beginMetadataApplyMutation, endMetadataApplyMutation } =
      await import("./metadata-apply-active.js");
    const { reconcileLibraryCatalog } = await import("./library-catalog.js");
    beginMetadataApplyMutation();
    try {
      const result = await reconcileLibraryCatalog(
        { listDirectory: async () => [] } as never,
        [],
        { mutationPriority: "interactive" }
      );
      assert.equal(result.deferredForUserSession, undefined);
      assert.ok(result.payload, "expected payload");
      assert.equal(result.noop, true);
    } finally {
      endMetadataApplyMutation();
    }
  });

  it("interactive reconcile runs when user apply queue is busy", async () => {
    const { resetUserMetadataApplyQueueForTests, enqueueUserMetadataApply } =
      await import("./user-metadata-apply-queue.js");
    resetUserMetadataApplyQueueForTests();
    let release: () => void = () => {};
    const gate = new Promise<void>((resolve) => {
      release = resolve;
    });
    const busy = enqueueUserMetadataApply("blocker", async () => {
      await gate;
      return true;
    });
    await new Promise<void>((r) => setTimeout(r, 10));
    const { reconcileLibraryCatalog } = await import("./library-catalog.js");
    const result = await reconcileLibraryCatalog(
      { listDirectory: async () => [] } as never,
      [],
      { mutationPriority: "interactive" }
    );
    assert.equal(result.skippedForUserApplyQueue, undefined);
    assert.ok(result.payload);
    release();
    await busy;
    resetUserMetadataApplyQueueForTests();
  });

  it("user cancel abort clears zombie pump and allows follow-up mutation", async () => {
    let releaseBg: () => void = () => {};
    const bgGate = new Promise<void>((resolve) => {
      releaseBg = resolve;
    });

    const bg = runCatalogMutation(async () => {
      await bgGate;
      return { tag: "bg" };
    }, "background", "reconcile");

    await new Promise<void>((r) => setTimeout(r, 20));
    assert.equal(getCatalogMutationQueueStats().mutationPumpRunning, true);

    requestUserCatalogCancel();
    abortCatalogMutationsForUserCancel();

    const afterCancel = getCatalogMutationQueueStats();
    assert.equal(afterCancel.mutationPumpRunning, false);
    assert.equal(afterCancel.mutationQueueLength, 0);

    releaseBg();
    const bgResult = await bg;
    assert.equal((bgResult as { coalesced?: boolean }).coalesced, true);

    const followUp = await runCatalogMutation(
      async () => ({ tag: "ok" }),
      "interactive",
      "reconcile"
    );
    assert.deepEqual(followUp, { tag: "ok" });
    assert.equal(getCatalogMutationQueueStats().mutationPumpRunning, false);
  });

  it("interactive preempt force-aborts in-flight background reconcile", async () => {
    let releaseBg: () => void = () => {};
    const bgGate = new Promise<void>((resolve) => {
      releaseBg = resolve;
    });

    const bg = runCatalogMutation(async () => {
      await bgGate;
      return { tag: "bg-reconcile" };
    }, "background", "reconcile");

    await new Promise<void>((r) => setTimeout(r, 20));
    assert.equal(getCatalogMutationQueueStats().mutationPumpRunning, true);
    assert.equal(getCatalogMutationQueueStats().mutationPumpKind, "reconcile");

    preemptBackgroundCatalogMutationsForInteractive();

    const after = getCatalogMutationQueueStats();
    assert.equal(after.mutationPumpRunning, false);

    releaseBg();
    const bgResult = await bg;
    assert.equal((bgResult as { coalesced?: boolean }).coalesced, true);
  });

  it("interactive reconcile runs while catalog background is paused", async () => {
    const { setCatalogBackgroundPaused } = await import(
      "./catalog-background-pause.js"
    );
    const { reconcileLibraryCatalog } = await import("./library-catalog.js");
    setCatalogBackgroundPaused(true);
    try {
      const result = await reconcileLibraryCatalog(
        { listDirectory: async () => [] } as never,
        [],
        { mutationPriority: "interactive" }
      );
      assert.equal(result.skippedForBackgroundPause, undefined);
      assert.ok(result.payload);
    } finally {
      setCatalogBackgroundPaused(false);
    }
  });
});
