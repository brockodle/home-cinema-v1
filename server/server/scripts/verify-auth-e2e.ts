/**
 * E2E smoke for JWT auth against a running Home Cinema API.
 *
 * Usage:
 *   HOMECINEMA_BASE_URL=http://127.0.0.1:8789 \
 *   AUTH_E2E_EMAIL=you@example.com AUTH_E2E_PASSWORD='your-long-password1' \
 *   npm run verify:auth -w server
 *
 * Or register once when the users DB is empty (omit credentials to auto-register).
 */
const base = (process.env.HOMECINEMA_BASE_URL ?? "http://127.0.0.1:8789").replace(
  /\/$/,
  ""
);

async function main(): Promise<void> {
  const email =
    (process.env.AUTH_E2E_EMAIL ?? "").trim().toLowerCase() ||
    `e2e-${Date.now()}@example.com`;
  const password =
    process.env.AUTH_E2E_PASSWORD ?? `e2e-password-${Date.now()}!`;

  const unauth = await fetch(`${base}/api/now-playing`);
  if (unauth.status !== 401) {
    throw new Error(`expected 401 without token, got ${unauth.status}`);
  }
  console.log("ok: unauthenticated now-playing → 401");

  let token: string | undefined;
  const loginRes = await fetch(`${base}/api/auth/login`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ email, password }),
  });
  if (loginRes.ok) {
    const body = (await loginRes.json()) as { token?: string };
    token = body.token;
    console.log("ok: login");
  } else {
    const reg = await fetch(`${base}/api/auth/register`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ email, password }),
    });
    if (!reg.ok) {
      const t = await reg.text();
      throw new Error(`register failed ${reg.status}: ${t}`);
    }
    const body = (await reg.json()) as { token?: string };
    token = body.token;
    console.log("ok: register (bootstrap)");
  }
  if (!token) throw new Error("no token returned");

  const me = await fetch(`${base}/api/auth/me`, {
    headers: { Authorization: `Bearer ${token}` },
  });
  if (!me.ok) throw new Error(`me failed ${me.status}`);
  console.log("ok: /api/auth/me");

  // Prefer library browse when roots exist; fall back to now-playing (always registered).
  const browse = await fetch(`${base}/api/library/browse?category=movie`, {
    headers: { Authorization: `Bearer ${token}` },
  });
  if (browse.status === 200) {
    console.log("ok: authenticated browse → 200");
  } else {
    const np = await fetch(`${base}/api/now-playing`, {
      headers: { Authorization: `Bearer ${token}` },
    });
    if (np.status !== 200) {
      throw new Error(
        `expected browse 200 or now-playing 200 with token, got browse=${browse.status} now-playing=${np.status}`
      );
    }
    console.log(
      `ok: authenticated now-playing → 200 (browse=${browse.status}; no library roots?)`
    );
  }

  // sessionVersion bump invalidates token
  const bump = await fetch(`${base}/api/auth/logout-all`, {
    method: "POST",
    headers: { Authorization: `Bearer ${token}` },
  });
  if (!bump.ok) throw new Error(`logout-all failed ${bump.status}`);
  const meStale = await fetch(`${base}/api/auth/me`, {
    headers: { Authorization: `Bearer ${token}` },
  });
  if (meStale.status !== 401) {
    throw new Error(`expected 401 after logout-all, got ${meStale.status}`);
  }
  console.log("ok: sessionVersion bump → 401");
  console.log("verify-auth-e2e: PASS");
}

main().catch((e) => {
  console.error("verify-auth-e2e: FAIL", e);
  process.exit(1);
});
