import { describe, it, beforeEach, mock } from "node:test";
import assert from "node:assert/strict";
import { igdbConfigured, igdbPost, igdbResetRateLimiterForTests, igdbResetTokenCacheForTests } from "./igdb-client.js";

describe("igdb-client", () => {
  beforeEach(() => {
    igdbResetTokenCacheForTests();
    igdbResetRateLimiterForTests();
    delete process.env.IGDB_CLIENT_ID;
    delete process.env.IGDB_CLIENT_SECRET;
  });

  it("igdbConfigured is false without credentials", () => {
    assert.equal(igdbConfigured(), false);
  });

  it("igdbConfigured is true with both credentials", () => {
    process.env.IGDB_CLIENT_ID = "id";
    process.env.IGDB_CLIENT_SECRET = "secret";
    assert.equal(igdbConfigured(), true);
  });

  it("igdbPost fetches token then calls API", async () => {
    process.env.IGDB_CLIENT_ID = "cid";
    process.env.IGDB_CLIENT_SECRET = "csec";
    const originalFetch = globalThis.fetch;
    let call = 0;
    globalThis.fetch = mock.fn(async (url: string, init?: RequestInit) => {
      call++;
      if (url.includes("oauth2/token")) {
        return new Response(
          JSON.stringify({ access_token: "tok", expires_in: 3600 }),
          { status: 200 }
        );
      }
      assert.equal(init?.method, "POST");
      assert.match(String(url), /api\.igdb\.com/);
      return new Response(JSON.stringify([{ game: 42 }]), { status: 200 });
    }) as typeof fetch;
    try {
      const rows = await igdbPost<{ game: number }>(
        "external_games",
        'fields game; where uid = "730" & external_game_source = 1;'
      );
      assert.equal(rows[0]?.game, 42);
      assert.ok(call >= 2);
    } finally {
      globalThis.fetch = originalFetch;
    }
  });
});
