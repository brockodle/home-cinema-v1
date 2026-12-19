import Database from "better-sqlite3";
import { randomUUID } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

export type AuthUserRow = {
  id: string;
  email: string;
  passwordHash: string;
  sessionVersion: number;
  createdAt: string;
};

function authDbFilePath(): string {
  const fromEnv = (process.env.AUTH_DB_FILE ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv)
      ? fromEnv
      : path.join(process.cwd(), fromEnv);
  }
  return path.join(__dirname, "..", "..", "data", "auth.db");
}

let db: Database.Database | null = null;

function conn(): Database.Database {
  if (db) return db;
  const dbPath = authDbFilePath();
  fs.mkdirSync(path.dirname(dbPath), { recursive: true });
  db = new Database(dbPath);
  db.pragma("journal_mode = WAL");
  db.exec(`
    CREATE TABLE IF NOT EXISTS users (
      id TEXT PRIMARY KEY NOT NULL,
      email TEXT NOT NULL UNIQUE COLLATE NOCASE,
      password_hash TEXT NOT NULL,
      session_version INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_users_email ON users(email);
  `);
  return db;
}

function mapRow(row: Record<string, unknown>): AuthUserRow {
  return {
    id: String(row.id),
    email: String(row.email),
    passwordHash: String(row.password_hash),
    sessionVersion: Number(row.session_version) || 1,
    createdAt: String(row.created_at),
  };
}

export function authUserCount(): number {
  const row = conn().prepare(`SELECT COUNT(*) AS n FROM users`).get() as {
    n: number;
  };
  return Number(row?.n) || 0;
}

export function findUserByEmail(email: string): AuthUserRow | null {
  const row = conn()
    .prepare(`SELECT * FROM users WHERE email = ? COLLATE NOCASE`)
    .get(email.trim()) as Record<string, unknown> | undefined;
  return row ? mapRow(row) : null;
}

export function findUserById(id: string): AuthUserRow | null {
  const row = conn()
    .prepare(`SELECT * FROM users WHERE id = ?`)
    .get(id) as Record<string, unknown> | undefined;
  return row ? mapRow(row) : null;
}

export function createUser(email: string, passwordHash: string): AuthUserRow {
  const id = randomUUID();
  const createdAt = new Date().toISOString();
  conn()
    .prepare(
      `INSERT INTO users (id, email, password_hash, session_version, created_at)
       VALUES (?, ?, ?, 1, ?)`
    )
    .run(id, email.trim().toLowerCase(), passwordHash, createdAt);
  const user = findUserById(id);
  if (!user) throw new Error("failed_to_create_user");
  return user;
}

export function bumpSessionVersion(userId: string): AuthUserRow | null {
  conn()
    .prepare(
      `UPDATE users SET session_version = session_version + 1 WHERE id = ?`
    )
    .run(userId);
  return findUserById(userId);
}

export function updatePasswordHash(
  userId: string,
  passwordHash: string
): AuthUserRow | null {
  conn()
    .prepare(
      `UPDATE users
       SET password_hash = ?, session_version = session_version + 1
       WHERE id = ?`
    )
    .run(passwordHash, userId);
  return findUserById(userId);
}

export function publicUser(user: AuthUserRow): {
  id: string;
  email: string;
  sessionVersion: number;
} {
  return {
    id: user.id,
    email: user.email,
    sessionVersion: user.sessionVersion,
  };
}
