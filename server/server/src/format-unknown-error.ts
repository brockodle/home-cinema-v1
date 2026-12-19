import { inspect } from "node:util";

/** @awo00/smb2 `Client.send` rejects with a parsed Response (not Error); may contain cycles via `.request`. */
/** Matches @awo00/smb2 `StatusCode` numeric values (unsigned NT status). */
const SMB2_STATUS_NAMES: Record<number, string> = {
  0: "Success",
  259: "Pending",
  [3221225494]: "MoreProcessingRequired",
  [3221225524]: "FileNameNotFound",
  [3221225530]: "FilePathNotFound",
  [3221225768]: "FileClosed",
  /** Wrong password */
  [3221225578]: "WrongPassword",
  /** Bad username/password/domain, or account cannot log on this way */
  [3221225581]: "LogonFailure",
  [3221225819]: "LogonTypeNotGranted",
};

function formatSmb2ResponseReject(o: Record<string, unknown>): string | null {
  const hdr = o.header;
  if (!hdr || typeof hdr !== "object") return null;
  const h = hdr as Record<string, unknown>;
  if (typeof h.status !== "number") return null;
  const st = h.status >>> 0;
  const hex = `0x${st.toString(16)}`;
  const name = SMB2_STATUS_NAMES[st] ?? SMB2_STATUS_NAMES[h.status];
  const typeName = typeof o.typeName === "string" ? o.typeName : "";
  const parts = ["SMB", hex];
  if (name) parts.push(`(${name})`);
  if (typeName) parts.push(`packet=${typeName}`);
  let line = parts.join(" ");
  if (
    typeName === "SessionSetup" &&
    (st === 3221225581 || st === 3221225578 || st === 3221225819)
  ) {
    line +=
      " — login rejected before any share was opened (host is reachable; fix SMB_USERNAME / SMB_PASSWORD / SMB_DOMAIN — Synology: often leave domain empty or use WORKGROUP)";
  }
  return line;
}

function inspectUnknown(e: unknown): string {
  return inspect(e, {
    depth: 6,
    breakLength: 120,
    maxStringLength: 400,
    maxArrayLength: 30,
  });
}

/** SMB and other deps often reject with plain objects, not `Error` — `String(x)` becomes `[object Object]`. */
export function formatUnknownError(e: unknown): string {
  if (e instanceof Error) {
    const m = e.message || e.name || "Error";
    if (m.startsWith("request_timeout:")) {
      return `${m} — SMB waited for a reply longer than SMB_REQUEST_TIMEOUT_MS (NAS busy, sleep, or network); usually not wrong credentials`;
    }
    if (m === "connect_timeout") {
      return `${m} — TCP connect to the NAS on port 445 exceeded SMB_CONNECT_TIMEOUT_MS`;
    }
    return m;
  }
  if (typeof e === "string") return e;
  if (e == null) return String(e);
  if (typeof e === "number" || typeof e === "boolean" || typeof e === "bigint") {
    return String(e);
  }
  if (typeof e === "object") {
    const o = e as Record<string, unknown>;
    const smb = formatSmb2ResponseReject(o);
    if (smb) return smb;
    for (const k of ["message", "Message", "msg", "error", "reason", "description"]) {
      const v = o[k];
      if (typeof v === "string" && v.trim()) return v;
    }
    const code = o.code ?? o.statusCode ?? o.status ?? o.name;
    const nested = o.data ?? o.body ?? o.details;
    const inner =
      nested && typeof nested === "object"
        ? formatUnknownError(nested)
        : typeof nested === "string"
          ? nested
          : "";
    if (code != null && String(code).trim()) {
      return inner ? `${code}: ${inner}` : String(code);
    }
    try {
      const s = JSON.stringify(e);
      if (s && s !== "{}") return s;
    } catch {
      /* circular */
    }
    return inspectUnknown(e);
  }
  return String(e);
}
