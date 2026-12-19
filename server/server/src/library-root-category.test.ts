import { describe, expect, it } from "vitest";
import { effectiveLibraryCategory } from "./library-root-category.js";
import type { LibraryRootEntry } from "./library-root.js";

describe("effectiveLibraryCategory", () => {
  it("returns explicit libraryCategory when set", () => {
    const entry = {
      id: 1,
      label: "Movies",
      url: "ssh://nas/Movies",
      backend: "ssh" as const,
      remoteBasePath: "/mnt/nas/Movies",
      libraryCategory: "movie" as const,
    };
    expect(effectiveLibraryCategory(entry)).toBe("movie");
  });

  it("infers movie from SSH path ending in Movies", () => {
    const entry: LibraryRootEntry = {
      id: 1,
      label: "syno1 Movies",
      url: "ssh://nas.example/mnt/media/movies/vol1/Movies",
      backend: "ssh",
      remoteBasePath: "/mnt/media/movies/vol1/Movies",
    };
    expect(effectiveLibraryCategory(entry)).toBe("movie");
  });
});
