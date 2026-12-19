import { SignJWT, jwtVerify } from "jose";

const TOKEN_TTL = "7d";

export type AuthTokenClaims = {
  userId: string;
  email: string;
  sessionVersion: number;
};

function jwtSecretBytes(): Uint8Array {
  const secret = (process.env.JWT_SECRET ?? "").trim();
  if (secret.length < 32) {
    if (process.env.NODE_ENV === "production") {
      throw new Error(
        "JWT_SECRET must be at least 32 characters in production"
      );
    }
    // Dev fallback — still long enough for jose HS256
    const fallback =
      secret.length > 0
        ? `${secret}${"x".repeat(Math.max(0, 32 - secret.length))}`
        : "homecinema-dev-jwt-secret-change-me!!";
    return new TextEncoder().encode(fallback);
  }
  return new TextEncoder().encode(secret);
}

export function assertJwtSecretConfigured(): void {
  const secret = (process.env.JWT_SECRET ?? "").trim();
  if (secret.length < 32) {
    const isProd = process.env.NODE_ENV === "production";
    const msg = `JWT_SECRET is ${secret.length === 0 ? "unset" : "too short"} (need ≥32 chars)`;
    if (isProd) {
      console.error(`[Home Cinema] Auth: ${msg}`);
      throw new Error(msg);
    }
    console.warn(`[Home Cinema] Auth: ${msg} — using insecure dev fallback`);
  }
}

export async function signAuthToken(claims: AuthTokenClaims): Promise<string> {
  return new SignJWT({
    userId: claims.userId,
    email: claims.email,
    sessionVersion: claims.sessionVersion,
  })
    .setProtectedHeader({ alg: "HS256" })
    .setSubject(claims.userId)
    .setIssuedAt()
    .setExpirationTime(TOKEN_TTL)
    .sign(jwtSecretBytes());
}

export async function verifyAuthToken(
  token: string
): Promise<AuthTokenClaims | null> {
  try {
    const { payload } = await jwtVerify(token, jwtSecretBytes());
    const userId =
      typeof payload.userId === "string"
        ? payload.userId
        : typeof payload.sub === "string"
          ? payload.sub
          : "";
    const email = typeof payload.email === "string" ? payload.email : "";
    const sessionVersion =
      typeof payload.sessionVersion === "number"
        ? payload.sessionVersion
        : Number(payload.sessionVersion);
    if (!userId || !email || !Number.isFinite(sessionVersion)) return null;
    return { userId, email, sessionVersion };
  } catch {
    return null;
  }
}
