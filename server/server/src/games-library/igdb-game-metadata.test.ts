import { describe, it } from "node:test";
import assert from "node:assert/strict";
import {
  gameMetadataNeedsPosterHydrate,
  gameNeedsIgdbEnrichment,
} from "./igdb-game-metadata.js";
import type { GameMetadata } from "./games-library-types.js";

function stubMeta(overrides: Partial<GameMetadata> = {}): GameMetadata {
  return {
    steamAppId: "730",
    title: "Counter-Strike 2",
    source: "igdb",
    confidence: 0.95,
    probedAt: new Date().toISOString(),
    ...overrides,
  };
}

describe("gameMetadataNeedsPosterHydrate", () => {
  it("returns true when coverUrl exists without posterLocalKey", () => {
    assert.equal(
      gameMetadataNeedsPosterHydrate(
        stubMeta({
          coverUrl: "https://images.igdb.com/igdb/image/upload/t_cover_big/co1.jpg",
        })
      ),
      true
    );
  });

  it("returns true when heroUrl exists without heroLocalKey", () => {
    assert.equal(
      gameMetadataNeedsPosterHydrate(
        stubMeta({
          heroUrl: "https://images.igdb.com/igdb/image/upload/t_1080p/ar1.jpg",
        })
      ),
      true
    );
  });

  it("returns false when cached keys exist", () => {
    assert.equal(
      gameMetadataNeedsPosterHydrate(
        stubMeta({
          coverUrl: "https://images.igdb.com/igdb/image/upload/t_cover_big/co1.jpg",
          posterLocalKey: "abc123.jpg",
          heroUrl: "https://images.igdb.com/igdb/image/upload/t_1080p/ar1.jpg",
          heroLocalKey: "def456.jpg",
        })
      ),
      false
    );
  });
});

describe("gameNeedsIgdbEnrichment", () => {
  it("returns false when IGDB is not configured", async () => {
    const prevId = process.env.IGDB_CLIENT_ID;
    const prevSecret = process.env.IGDB_CLIENT_SECRET;
    delete process.env.IGDB_CLIENT_ID;
    delete process.env.IGDB_CLIENT_SECRET;
    try {
      assert.equal(await gameNeedsIgdbEnrichment("730"), false);
    } finally {
      if (prevId != null) process.env.IGDB_CLIENT_ID = prevId;
      if (prevSecret != null) process.env.IGDB_CLIENT_SECRET = prevSecret;
    }
  });
});
