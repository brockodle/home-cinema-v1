/**
 * Run: `npm run test:ssh-library -w server`
 */
import assert from "node:assert/strict";
import { test } from "node:test";

test("loadSshLibraryConfig prefers LIBRARY_SSH_* over legacy names", async () => {
  const keys = [
    "LIBRARY_SSH_HOST",
    "LIBRARY_SSH_USER",
    "LIBRARY_SSH_PASSWORD",
    "LIBRARY_SSH_PORT",
    "SSH_LIBRARY_HOST",
    "SSH_LIBRARY_USER",
    "SSH_LIBRARY_PASSWORD",
    "SMB_USERNAME",
    "SMB_PASSWORD",
  ] as const;
  const prev: Record<string, string | undefined> = {};
  for (const k of keys) prev[k] = process.env[k];
  try {
    process.env.LIBRARY_SSH_HOST = "nas.example";
    process.env.LIBRARY_SSH_USER = "canonical-user";
    process.env.LIBRARY_SSH_PASSWORD = "canonical-pass";
    process.env.LIBRARY_SSH_PORT = "2222";
    process.env.SSH_LIBRARY_USER = "legacy-ssh-user";
    process.env.SMB_USERNAME = "legacy-smb-user";
    const { loadSshLibraryConfig } = await import("./ssh-library-env.js");
    const cfg = loadSshLibraryConfig();
    assert.ok(cfg);
    assert.equal(cfg!.host, "nas.example");
    assert.equal(cfg!.username, "canonical-user");
    assert.equal(cfg!.password, "canonical-pass");
    assert.equal(cfg!.port, 2222);
  } finally {
    for (const k of keys) {
      if (prev[k] !== undefined) process.env[k] = prev[k]!;
      else delete process.env[k];
    }
  }
});

test("sshLibraryConfigured is true when only SSH_LIBRARY_HOST is set", async () => {
  const prevHost = process.env.LIBRARY_SSH_HOST;
  const prevLegacy = process.env.SSH_LIBRARY_HOST;
  try {
    delete process.env.LIBRARY_SSH_HOST;
    process.env.SSH_LIBRARY_HOST = "legacy-host";
    const { sshLibraryConfigured } = await import("./ssh-library-env.js");
    assert.equal(sshLibraryConfigured(), true);
  } finally {
    if (prevHost !== undefined) process.env.LIBRARY_SSH_HOST = prevHost;
    else delete process.env.LIBRARY_SSH_HOST;
    if (prevLegacy !== undefined) process.env.SSH_LIBRARY_HOST = prevLegacy;
    else delete process.env.SSH_LIBRARY_HOST;
  }
});
