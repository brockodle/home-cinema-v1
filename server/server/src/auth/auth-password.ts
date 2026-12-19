import bcrypt from "bcryptjs";

const BCRYPT_COST = 12;

export function validatePasswordPolicy(password: string): {
  valid: boolean;
  errors: string[];
} {
  const errors: string[] = [];
  if (password.length < 10) {
    errors.push("Password must be at least 10 characters");
  }
  if (!/[^A-Za-z]/.test(password)) {
    errors.push("Password must include at least one number or symbol");
  }
  return { valid: errors.length === 0, errors };
}

export async function hashPassword(password: string): Promise<string> {
  return bcrypt.hash(password, BCRYPT_COST);
}

export async function verifyPassword(
  password: string,
  hash: string
): Promise<boolean> {
  return bcrypt.compare(password, hash);
}
