import { describe, expect, it } from "vitest";
import {
  applyMultipartFields,
  parseMultipartFileName,
  multipartGroupId,
} from "./movie-multipart.js";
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

describe("parseMultipartFileName", () => {
  it("parses - part1 suffix", () => {
    expect(parseMultipartFileName("The Fellowship of the Ring - part1.mkv")).toEqual(
      { baseTitle: "The Fellowship of the Ring", partIndex: 1 }
    );
  });

  it("parses - pt2 alias", () => {
    expect(parseMultipartFileName("The Fellowship of the Ring - pt2.mkv")).toEqual(
      { baseTitle: "The Fellowship of the Ring", partIndex: 2 }
    );
  });
});

describe("applyMultipartFields", () => {
  it("groups cross-root parts by base title", () => {
    const items = applyMultipartFields([
      movieItem({
        root: 3,
        path: "ext/Fellowship - part1.mkv",
        fileName: "The Fellowship of the Ring - part1.mkv",
      }),
      movieItem({
        root: 4,
        path: "Fellowship - part2.mkv",
        fileName: "The Fellowship of the Ring - part2.mkv",
      }),
    ]);
    const gid = multipartGroupId("The Fellowship of the Ring");
    expect(items[0]!.multipart?.groupId).toBe(gid);
    expect(items[1]!.multipart?.groupId).toBe(gid);
    expect(items[0]!.multipart?.partCount).toBe(2);
  });

  it("does not tag Star Trek replica filenames", () => {
    const items = applyMultipartFields([
      movieItem({
        root: 1,
        path: "Star Trek (2009).mkv",
        fileName: "Star Trek (2009).mkv",
      }),
    ]);
    expect(items[0]!.multipart).toBeUndefined();
  });
});
