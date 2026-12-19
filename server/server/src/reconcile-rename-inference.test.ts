import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { inferExternalRenamesFromReconcileDiff } from "./library-external-rename.js";
import type { CatalogItem } from "./library-catalog.js";

function item(root: number, rel: string, stamp: string): CatalogItem {
  return {
    root,
    path: rel,
    category: "movie",
    fileName: rel.split("/").pop() ?? rel,
    title: rel,
    posterUrl: null,
    overview: null,
    kind: "movie",
    contentStamp: stamp,
  };
}

describe("inferExternalRenamesFromReconcileDiff", () => {
  it("pairs removed+added on same root with identical contentStamp", () => {
    const oldMap = new Map<string, CatalogItem>([
      ["0:Movies/Old Title.mkv", item(0, "Movies/Old Title.mkv", "s12345")],
    ]);
    const newByKey = new Map([
      [
        "0:Movies/New Title.mkv",
        {
          root: 0,
          path: "Movies/New Title.mkv",
          fileName: "New Title.mkv",
          fileSize: 12345,
        },
      ],
    ]);
    const walked = new Set([0]);
    const stampFromSize = (n?: number) =>
      n != null && n > 0 ? `s${n}` : "na";

    const pairs = inferExternalRenamesFromReconcileDiff(
      oldMap,
      newByKey,
      walked,
      stampFromSize
    );
    assert.equal(pairs.length, 1);
    assert.equal(pairs[0]!.oldItem.path, "Movies/Old Title.mkv");
    assert.equal(pairs[0]!.newPath, "Movies/New Title.mkv");
    assert.equal(pairs[0]!.contentStamp, "s12345");
  });

  it("does not pair when contentStamp differs", () => {
    const oldMap = new Map<string, CatalogItem>([
      ["0:Movies/A.mkv", item(0, "Movies/A.mkv", "s100")],
    ]);
    const newByKey = new Map([
      [
        "0:Movies/B.mkv",
        {
          root: 0,
          path: "Movies/B.mkv",
          fileName: "B.mkv",
          fileSize: 200,
        },
      ],
    ]);
    const pairs = inferExternalRenamesFromReconcileDiff(
      oldMap,
      newByKey,
      new Set([0]),
      (n) => (n != null && n > 0 ? `s${n}` : "na")
    );
    assert.equal(pairs.length, 0);
  });
});
