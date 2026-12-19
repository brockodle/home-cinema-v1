import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { after, before, describe, it } from "node:test";
import {
  hashPassword,
  validatePasswordPolicy,
  verifyPassword,
} from "./auth-password.js";
import { signAuthToken, verifyAuthToken } from "./auth-jwt.js";
import {
  authUserCount,
  createUser,
  findUserByEmail,
  bumpSessionVersion,
} from "./auth-store.js";

describe("auth password + jwt", () => {
  let prevDb: string | undefined;
  let prevSecret: string | undefined;
  let dir: string;

  before(() => {
    dir = mkdtempSync(path.join(tmpdir(), "hc-auth-"));
    prevDb = process.env.AUTH_DB_FILE;
    prevSecret = process.env.JWT_SECRET;
    process.env.AUTH_DB_FILE = path.join(dir, "auth.db");
    process.env.JWT_SECRET = "test-secret-at-least-32-characters!!";
  });

  after(() => {
    if (prevDb === undefined) delete process.env.AUTH_DB_FILE;
    else process.env.AUTH_DB_FILE = prevDb;
    if (prevSecret === undefined) delete process.env.JWT_SECRET;
    else process.env.JWT_SECRET = prevSecret;
    rmSync(dir, { recursive: true, force: true });
  });

  it("enforces password policy", () => {
    assert.equal(validatePasswordPolicy("short").valid, false);
    assert.equal(validatePasswordPolicy("allletterspass").valid, false);
    assert.equal(validatePasswordPolicy("goodpassword1").valid, true);
  });

  it("hashes and verifies passwords", async () => {
    const hash = await hashPassword("goodpassword1");
    assert.equal(await verifyPassword("goodpassword1", hash), true);
    assert.equal(await verifyPassword("wrong", hash), false);
  });

  it("creates users and signs session-versioned tokens", async () => {
    assert.equal(authUserCount(), 0);
    const hash = await hashPassword("goodpassword1");
    const user = createUser("admin@example.com", hash);
    assert.equal(findUserByEmail("Admin@Example.com")?.id, user.id);

    const token = await signAuthToken({
      userId: user.id,
      email: user.email,
      sessionVersion: user.sessionVersion,
    });
    const claims = await verifyAuthToken(token);
    assert.equal(claims?.userId, user.id);
    assert.equal(claims?.sessionVersion, 1);

    const bumped = bumpSessionVersion(user.id);
    assert.equal(bumped?.sessionVersion, 2);
    const stale = await verifyAuthToken(token);
    assert.equal(stale?.sessionVersion, 1);
    // Middleware would reject via DB compare; token itself still verifies.
    assert.ok(stale);
  });
});
