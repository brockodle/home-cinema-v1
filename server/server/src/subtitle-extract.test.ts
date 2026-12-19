import { describe, expect, it } from "vitest";
import type { LibraryFileRef } from "./library-file-ref.js";
import { subtitleExtractInputForFileRef } from "./subtitle-extract.js";

describe("subtitleExtractInputForFileRef", () => {
  it("uses absolute path for local backend", () => {
    const ref: LibraryFileRef = {
      backend: "local",
      absolutePath: "/mnt/media/Movies/foo.mkv",
    };
    expect(
      subtitleExtractInputForFileRef(
        ref,
        "http://127.0.0.1:8787/api/library/subtitle/extract?root=0&path=foo.mkv",
        0,
        "foo.mkv"
      )
    ).toBe("/mnt/media/Movies/foo.mkv");
  });

  it("uses internal HTTP URL for ssh backend", () => {
    const ref: LibraryFileRef = {
      backend: "ssh",
      remotePath: "/volume1/media/foo.mkv",
    };
    const url = subtitleExtractInputForFileRef(
      ref,
      "http://127.0.0.1:8787/api/library/subtitle/extract?root=0&path=foo.mkv",
      0,
      "foo.mkv"
    );
    expect(url).toContain("/api/library/file");
    expect(url).toContain("path=foo.mkv");
  });
});
