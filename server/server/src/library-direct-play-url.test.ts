/**
 * Run: `npx tsx --test src/library-direct-play-url.test.ts` from server/
 */
import assert from "node:assert/strict";
import { test } from "node:test";
import {
  libraryFileRefToDirectPlayUrl,
  libraryFileRefToDirectPlayUrlOrNull,
} from "./library-direct-play-url.js";

test("libraryFileRefToDirectPlayUrlOrNull returns null for SSH backend", () => {
  assert.equal(
    libraryFileRefToDirectPlayUrlOrNull({
      backend: "ssh",
      remotePath: "/mnt/nas/Movies/Film.mkv",
    }),
    null
  );
});

test("libraryFileRefToDirectPlayUrlOrNull builds file URL for local backend", () => {
  const url = libraryFileRefToDirectPlayUrlOrNull({
    backend: "local",
    absolutePath: "/mnt/nas/Movies/Film.mkv",
  });
  assert.ok(url?.startsWith("file://"));
  assert.ok(url?.includes("Film.mkv"));
});

test("libraryFileRefToDirectPlayUrl throws for SSH backend", () => {
  assert.throws(
    () =>
      libraryFileRefToDirectPlayUrl({
        backend: "ssh",
        remotePath: "/mnt/nas/Movies/Film.mkv",
      }),
    /SSH library files must be streamed/
  );
});
