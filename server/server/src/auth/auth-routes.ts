import type { Context, Hono } from "hono";
import {
  assertJwtSecretConfigured,
  signAuthToken,
} from "./auth-jwt.js";
import {
  hashPassword,
  validatePasswordPolicy,
  verifyPassword,
} from "./auth-password.js";
import {
  authUserCount,
  bumpSessionVersion,
  createUser,
  findUserByEmail,
  findUserById,
  publicUser,
  updatePasswordHash,
} from "./auth-store.js";
import {
  clientIpFromRequest,
  takeRateLimitSlot,
} from "./auth-rate-limit.js";
import { requireAuth } from "./auth-middleware.js";

type AuthUserPublic = { id: string; email: string; sessionVersion: number };

function getAuthUser(c: Context): AuthUserPublic {
  return (c as Context<{ Variables: { authUser: AuthUserPublic } }>).get(
    "authUser"
  );
}

function isValidEmail(email: string): boolean {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email);
}

function registrationAllowed(): boolean {
  const flag = (process.env.AUTH_ALLOW_REGISTER ?? "").trim().toLowerCase();
  // Explicit opt-in only — never open self-serve signup because the users table is empty.
  return flag === "1" || flag === "true" || flag === "yes";
}

export function registerAuthRoutes(app: Hono): void {
  assertJwtSecretConfigured();

  app.post("/api/auth/register", async (c) => {
    const ip = clientIpFromRequest(c);
    const rl = takeRateLimitSlot(`register:${ip}`, 3, 60 * 60 * 1000);
    if (!rl.allowed) {
      c.header("Retry-After", String(rl.retryAfterSec));
      return c.json({ error: "rate_limited", message: "Too many registrations" }, 429);
    }

    if (!registrationAllowed()) {
      return c.json(
        {
          error: "registration_closed",
          message:
            "Registration is closed. Provision users via AUTH_BOOTSTRAP_* or AUTH_ALLOW_REGISTER=1 on the server.",
        },
        403
      );
    }

    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    const b = body && typeof body === "object" ? (body as Record<string, unknown>) : {};
    const email = typeof b.email === "string" ? b.email.trim().toLowerCase() : "";
    const password = typeof b.password === "string" ? b.password : "";
    if (!email || !password) {
      return c.json({ error: "missing_fields", message: "Email and password required" }, 400);
    }
    if (!isValidEmail(email)) {
      return c.json({ error: "invalid_email" }, 400);
    }
    const policy = validatePasswordPolicy(password);
    if (!policy.valid) {
      return c.json(
        { error: "password_policy", message: policy.errors.join("; "), details: policy.errors },
        400
      );
    }
    if (findUserByEmail(email)) {
      return c.json({ error: "user_exists", message: "Unable to register with that email" }, 400);
    }

    const passwordHash = await hashPassword(password);
    const user = createUser(email, passwordHash);
    const token = await signAuthToken({
      userId: user.id,
      email: user.email,
      sessionVersion: user.sessionVersion,
    });
    console.log(`[Home Cinema] Auth: registered user ${user.email}`);
    return c.json({ user: publicUser(user), token }, 201);
  });

  app.post("/api/auth/login", async (c) => {
    const ip = clientIpFromRequest(c);
    const rl = takeRateLimitSlot(`login:${ip}`, 5, 15 * 60 * 1000);
    if (!rl.allowed) {
      c.header("Retry-After", String(rl.retryAfterSec));
      return c.json({ error: "rate_limited", message: "Too many login attempts" }, 429);
    }

    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    const b = body && typeof body === "object" ? (body as Record<string, unknown>) : {};
    const email = typeof b.email === "string" ? b.email.trim().toLowerCase() : "";
    const password = typeof b.password === "string" ? b.password : "";
    if (!email || !password) {
      return c.json({ error: "missing_fields", message: "Email and password required" }, 400);
    }

    const user = findUserByEmail(email);
    if (!user || !(await verifyPassword(password, user.passwordHash))) {
      console.log(`[Home Cinema] Auth: login failed for ${email || "(empty)"}`);
      return c.json({ error: "invalid_credentials", message: "Invalid email or password" }, 401);
    }

    const token = await signAuthToken({
      userId: user.id,
      email: user.email,
      sessionVersion: user.sessionVersion,
    });
    console.log(`[Home Cinema] Auth: login ok for ${user.email}`);
    return c.json({ user: publicUser(user), token });
  });

  app.get("/api/auth/me", requireAuth, async (c) => {
    return c.json({ user: getAuthUser(c) });
  });

  app.post("/api/auth/logout", requireAuth, async (c) => {
    // Stateless JWT — client drops token. Optional session bump not required for logout.
    return c.json({ ok: true });
  });

  app.post("/api/auth/change-password", requireAuth, async (c) => {
    const ip = clientIpFromRequest(c);
    const rl = takeRateLimitSlot(`pwchange:${ip}`, 5, 15 * 60 * 1000);
    if (!rl.allowed) {
      c.header("Retry-After", String(rl.retryAfterSec));
      return c.json({ error: "rate_limited" }, 429);
    }

    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    const b = body && typeof body === "object" ? (body as Record<string, unknown>) : {};
    const currentPassword =
      typeof b.currentPassword === "string" ? b.currentPassword : "";
    const newPassword = typeof b.newPassword === "string" ? b.newPassword : "";
    if (!currentPassword || !newPassword) {
      return c.json({ error: "missing_fields" }, 400);
    }
    const policy = validatePasswordPolicy(newPassword);
    if (!policy.valid) {
      return c.json(
        { error: "password_policy", message: policy.errors.join("; "), details: policy.errors },
        400
      );
    }

    const authUser = getAuthUser(c);
    const user = findUserById(authUser.id);
    if (!user || !(await verifyPassword(currentPassword, user.passwordHash))) {
      return c.json({ error: "invalid_credentials", message: "Current password is incorrect" }, 401);
    }

    const passwordHash = await hashPassword(newPassword);
    const updated = updatePasswordHash(user.id, passwordHash);
    if (!updated) return c.json({ error: "update_failed" }, 500);
    const token = await signAuthToken({
      userId: updated.id,
      email: updated.email,
      sessionVersion: updated.sessionVersion,
    });
    console.log(`[Home Cinema] Auth: password changed for ${updated.email}`);
    return c.json({ user: publicUser(updated), token });
  });

  /** Invalidate all sessions (bump sessionVersion) without changing password. */
  app.post("/api/auth/logout-all", requireAuth, async (c) => {
    const authUser = getAuthUser(c);
    const updated = bumpSessionVersion(authUser.id);
    if (!updated) return c.json({ error: "update_failed" }, 500);
    return c.json({ ok: true });
  });
}

/**
 * Create bootstrap admin from AUTH_BOOTSTRAP_EMAIL / AUTH_BOOTSTRAP_PASSWORD
 * when the users table is empty.
 */
export async function maybeBootstrapAuthUser(): Promise<void> {
  if (authUserCount() > 0) return;
  const email = (process.env.AUTH_BOOTSTRAP_EMAIL ?? "").trim().toLowerCase();
  const password = process.env.AUTH_BOOTSTRAP_PASSWORD ?? "";
  if (!email || !password) {
    console.log(
      "[Home Cinema] Auth: no users yet — POST /api/auth/register or set AUTH_BOOTSTRAP_EMAIL/PASSWORD"
    );
    return;
  }
  if (!isValidEmail(email)) {
    console.warn("[Home Cinema] Auth: AUTH_BOOTSTRAP_EMAIL is invalid; skipping bootstrap");
    return;
  }
  const policy = validatePasswordPolicy(password);
  if (!policy.valid) {
    console.warn(
      `[Home Cinema] Auth: AUTH_BOOTSTRAP_PASSWORD fails policy (${policy.errors.join("; ")}); skipping`
    );
    return;
  }
  const passwordHash = await hashPassword(password);
  const user = createUser(email, passwordHash);
  console.log(`[Home Cinema] Auth: bootstrapped admin ${user.email}`);
}
