/** Minimal Steam KeyValues (VDF) parser — tolerant of tabs and quoted keys. */

export type VdfValue = string | { [key: string]: VdfValue };

export type VdfObject = { [key: string]: VdfValue };

function skipWs(s: string, i: number): number {
  while (i < s.length && /\s/.test(s[i]!)) i++;
  return i;
}

function readQuotedString(s: string, i: number): { value: string; next: number } {
  if (s[i] !== '"') throw new Error(`Expected quote at ${i}`);
  let out = "";
  i++;
  while (i < s.length) {
    const ch = s[i]!;
    if (ch === "\\" && i + 1 < s.length) {
      out += s[i + 1]!;
      i += 2;
      continue;
    }
    if (ch === '"') return { value: out, next: i + 1 };
    out += ch;
    i++;
  }
  throw new Error("Unterminated quoted string");
}

function readToken(s: string, i: number): { value: string; next: number } {
  i = skipWs(s, i);
  if (s[i] === '"') return readQuotedString(s, i);
  let out = "";
  while (i < s.length && !/\s/.test(s[i]!) && s[i] !== "{") {
    out += s[i]!;
    i++;
  }
  if (!out) throw new Error(`Empty token at ${i}`);
  return { value: out, next: i };
}

function parseObject(s: string, i: number): { obj: VdfObject; next: number } {
  i = skipWs(s, i);
  if (s[i] !== "{") throw new Error(`Expected { at ${i}`);
  i++;
  const obj: VdfObject = {};
  while (i < s.length) {
    i = skipWs(s, i);
    if (i >= s.length) break;
    if (s[i] === "}") return { obj, next: i + 1 };
    const keyTok = readToken(s, i);
    i = skipWs(s, keyTok.next);
    if (i < s.length && s[i] === "{") {
      const nested = parseObject(s, i);
      obj[keyTok.value] = nested.obj;
      i = nested.next;
      continue;
    }
    const valTok = readToken(s, i);
    obj[keyTok.value] = valTok.value;
    i = valTok.next;
  }
  throw new Error("Unclosed VDF object");
}

export function parseVdf(text: string): VdfObject {
  const trimmed = text.replace(/^\uFEFF/, "").trim();
  if (!trimmed) return {};
  let i = skipWs(trimmed, 0);
  const rootKey = readToken(trimmed, i);
  i = skipWs(trimmed, rootKey.next);
  const { obj } = parseObject(trimmed, i);
  return { [rootKey.value]: obj };
}

export function vdfChildString(
  obj: VdfObject | undefined,
  key: string
): string | undefined {
  if (!obj) return undefined;
  const v = obj[key];
  return typeof v === "string" ? v : undefined;
}

export function vdfChildObject(
  obj: VdfObject | undefined,
  key: string
): VdfObject | undefined {
  if (!obj) return undefined;
  const v = obj[key];
  return v && typeof v === "object" && !Array.isArray(v)
    ? (v as VdfObject)
    : undefined;
}

/** Returns root inner object (unwrap single top-level key). */
export function vdfRootInner(parsed: VdfObject): VdfObject {
  const keys = Object.keys(parsed);
  if (keys.length === 1) {
    const inner = parsed[keys[0]!];
    if (inner && typeof inner === "object" && !Array.isArray(inner)) {
      return inner as VdfObject;
    }
  }
  return parsed;
}
