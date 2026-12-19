import { describe, expect, it } from "vitest";
import { applyReplicaFields, replicaKeyForFileName } from "./movie-replica-groups.js";
import type { CatalogItem } from "./library-catalog.js";

function movieItem(
  partial: Partial<CatalogItem> & Pick<CatalogItem, "root" | "path" | "fileName">
): CatalogItem {
  return {
    category: "movie",
    kind: "movie",
    title: partial.fileName,
    posterUrl: null,
    overview: null,
    ...partial,
  };
}

describe("applyReplicaFields", () => {
  it("flags cross-root identical filenames", () => {
    const items = applyReplicaFields([
      movieItem({
        root: 1,
        path: "Star Trek (2009).mkv",
        fileName: "Star Trek (2009).mkv",
      }),
      movieItem({
        root: 4,
        path: "Star Trek (2009).mkv",
        fileName: "Star Trek (2009).mkv",
      }),
    ]);
    expect(items[0]!.crossRootReplica).toBe(true);
    expect(items[0]!.replicaPeerCount).toBe(2);
    expect(replicaKeyForFileName("Star Trek (2009).mkv")).toBe(
      items[0]!.replicaKey
    );
  });

  it("does not flag multipart filenames as replicas", () => {
    const items = applyReplicaFields([
      movieItem({
        root: 3,
        path: "a.mkv",
        fileName: "Movie - part1.mkv",
      }),
      movieItem({
        root: 3,
        path: "b.mkv",
        fileName: "Movie - part2.mkv",
      }),
    ]);
    expect(items[0]!.crossRootReplica).not.toBe(true);
  });
});
