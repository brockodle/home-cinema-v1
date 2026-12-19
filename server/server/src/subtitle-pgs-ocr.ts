/**
 * PGS / bitmap subtitle → SRT via OCR (pgsrip + RapidOCR/tesseract).
 * ffmpeg cannot convert image subs to text; this is the supported path for
 * Blu-ray PGS tracks used as overlay/sideload during direct play.
 *
 * All heavy work uses async `spawn` (never spawnSync) so the Node event loop
 * stays responsive for NP heartbeats / progress while OCR runs.
 */

import { spawn, spawnSync } from "node:child_process";
import {
  existsSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { isFfmpegAvailable } from "./remux.js";

const OCR_TIMEOUT_MS = 15 * 60 * 1000;
/** Blu-ray MKV PGS demux over SMB/local disk can exceed 3 minutes. */
const SUP_EXTRACT_TIMEOUT_MS = 15 * 60 * 1000;

let _pgsripOk: boolean | null = null;
let _pgsripBin: string | null = null;

function pgsripHelpLooksOk(stdout: string, stderr: string, status: number | null): boolean {
  const out = `${stdout}\n${stderr}`.toLowerCase();
  if (out.includes("libgl.so") || out.includes("importerror")) return false;
  if (status === 0) return true;
  return out.includes("usage") && out.includes("pgs");
}

function pgsripCandidateBins(): string[] {
  const home = process.env.HOME?.trim() || "";
  const out: string[] = ["pgsrip"];
  if (home) {
    out.push(
      path.join(home, ".local", "bin", "pgsrip"),
      path.join(home, ".local", "share", "uv", "tools", "pgsrip", "bin", "pgsrip")
    );
  }
  // Synology / container installs often put tools next to the server cwd.
  out.push(
    path.join(process.cwd(), "bin", "pgsrip"),
    path.join(process.cwd(), ".venv", "bin", "pgsrip")
  );
  return out;
}

/** Resolve `pgsrip` on PATH, common user install paths, or `python3 -m pgsrip`. */
export function resolvePgsripCommand(): {
  cmd: string;
  prefixArgs: string[];
} | null {
  if (_pgsripOk === true && _pgsripBin) {
    return _pgsripBin === "python3"
      ? { cmd: "python3", prefixArgs: ["-m", "pgsrip"] }
      : { cmd: _pgsripBin, prefixArgs: [] };
  }
  for (const bin of pgsripCandidateBins()) {
    try {
      if (bin !== "pgsrip" && !existsSync(bin)) continue;
      const which = spawnSync(bin, ["--help"], {
        encoding: "utf8",
        timeout: 8000,
      });
      if (
        pgsripHelpLooksOk(which.stdout ?? "", which.stderr ?? "", which.status)
      ) {
        _pgsripOk = true;
        _pgsripBin = bin;
        return { cmd: bin, prefixArgs: [] };
      }
    } catch {
      /* try next */
    }
  }
  try {
    const py = spawnSync("python3", ["-m", "pgsrip", "--help"], {
      encoding: "utf8",
      timeout: 15_000,
    });
    if (pgsripHelpLooksOk(py.stdout ?? "", py.stderr ?? "", py.status)) {
      _pgsripOk = true;
      _pgsripBin = "python3";
      return { cmd: "python3", prefixArgs: ["-m", "pgsrip"] };
    }
  } catch {
    /* missing */
  }
  _pgsripOk = null;
  _pgsripBin = null;
  return null;
}

export function isPgsOcrAvailable(): boolean {
  return resolvePgsripCommand() != null && isFfmpegAvailable();
}

/** Map ffprobe / ISO-ish language tags to pgsrip `-l` codes. */
export function pgsripLanguageFlag(lang: string | undefined): string | null {
  const raw = (lang ?? "").trim().toLowerCase();
  if (!raw || raw === "und" || raw === "unknown") return null;
  const map: Record<string, string> = {
    eng: "en",
    en: "en",
    english: "en",
    deu: "de",
    ger: "de",
    de: "de",
    fra: "fr",
    fre: "fr",
    fr: "fr",
    spa: "es",
    es: "es",
    ita: "it",
    it: "it",
    jpn: "ja",
    ja: "ja",
    nld: "nl",
    dut: "nl",
    nl: "nl",
    dan: "da",
    da: "da",
    por: "pt",
    pt: "pt",
    "pt-br": "pt-BR",
    pob: "pt-BR",
    chi: "zh",
    zho: "zh",
    zh: "zh",
    kor: "ko",
    ko: "ko",
    rus: "ru",
    ru: "ru",
    swe: "sv",
    sv: "sv",
    nor: "no",
    nob: "no",
    no: "no",
    fin: "fi",
    fi: "fi",
    pol: "pl",
    pl: "pl",
  };
  return map[raw] ?? (raw.length <= 5 ? raw : null);
}

function runProcessAsync(
  cmd: string,
  args: string[],
  opts: {
    timeoutMs: number;
    cwd?: string;
    env?: NodeJS.ProcessEnv;
    signal?: AbortSignal;
  }
): Promise<{ status: number | null; stdout: string; stderr: string }> {
  return new Promise((resolve, reject) => {
    if (opts.signal?.aborted) {
      reject(new Error("subtitle_extract_aborted"));
      return;
    }
    const child = spawn(cmd, args, {
      cwd: opts.cwd,
      env: opts.env ?? process.env,
      stdio: ["ignore", "pipe", "pipe"],
    });
    const out: Buffer[] = [];
    const err: Buffer[] = [];
    let settled = false;

    const finish = (fn: () => void) => {
      if (settled) return;
      settled = true;
      opts.signal?.removeEventListener("abort", onAbort);
      clearTimeout(timer);
      fn();
    };

    const onAbort = () => {
      child.kill("SIGKILL");
      finish(() => reject(new Error("subtitle_extract_aborted")));
    };
    opts.signal?.addEventListener("abort", onAbort, { once: true });

    const timer = setTimeout(() => {
      child.kill("SIGKILL");
      finish(() =>
        reject(new Error(`process_timeout_${path.basename(cmd)}`))
      );
    }, opts.timeoutMs);

    child.stdout?.on("data", (c: Buffer) => out.push(c));
    child.stderr?.on("data", (c: Buffer) => err.push(c));
    child.on("error", (e) => {
      finish(() => reject(e));
    });
    child.on("close", (code) => {
      finish(() =>
        resolve({
          status: code,
          stdout: Buffer.concat(out).toString("utf8"),
          stderr: Buffer.concat(err).toString("utf8"),
        })
      );
    });
  });
}

function isLocalMkvPath(inputUrl: string): boolean {
  if (inputUrl.startsWith("http://") || inputUrl.startsWith("https://")) {
    return false;
  }
  return /\.mkv$/i.test(inputUrl) || /\.mks$/i.test(inputUrl);
}

async function tryMkvextractSup(
  localMkvPath: string,
  subtitleIndex: number,
  outSup: string,
  signal?: AbortSignal
): Promise<boolean> {
  // Prefer mkvextract — demuxes one track without ffmpeg scanning the whole file.
  try {
    const ver = spawnSync("mkvextract", ["--version"], {
      encoding: "utf8",
      timeout: 3000,
    });
    if (ver.status !== 0) return false;
  } catch {
    return false;
  }
  let mergeJson: { tracks?: Array<{ id?: number; type?: string }> };
  try {
    const merge = await runProcessAsync("mkvmerge", ["-J", localMkvPath], {
      timeoutMs: 60_000,
      signal,
    });
    if (merge.status !== 0) return false;
    mergeJson = JSON.parse(merge.stdout || "{}") as typeof mergeJson;
  } catch {
    return false;
  }
  const tracks = Array.isArray(mergeJson.tracks) ? mergeJson.tracks : [];
  const subs = tracks.filter((t) => t?.type === "subtitles");
  const byId = subs.find((t) => t.id === subtitleIndex);
  const tid =
    typeof byId?.id === "number"
      ? byId.id
      : typeof subs[0]?.id === "number"
        ? subs[0].id
        : null;
  if (tid == null) return false;
  try {
    const ext = await runProcessAsync(
      "mkvextract",
      ["tracks", localMkvPath, `${tid}:${outSup}`],
      { timeoutMs: SUP_EXTRACT_TIMEOUT_MS, signal }
    );
    if (ext.status !== 0 || !existsSync(outSup)) return false;
    return readFileSync(outSup).length >= 32;
  } catch {
    return false;
  }
}

async function extractSupToFile(
  inputUrl: string,
  subtitleIndex: number,
  outSup: string,
  signal?: AbortSignal
): Promise<void> {
  if (isLocalMkvPath(inputUrl)) {
    const ok = await tryMkvextractSup(
      inputUrl,
      Math.floor(subtitleIndex),
      outSup,
      signal
    );
    if (ok) return;
  }
  const ff = await runProcessAsync(
    "ffmpeg",
    [
      "-hide_banner",
      "-loglevel",
      "error",
      "-nostdin",
      "-i",
      inputUrl,
      "-map",
      `0:${subtitleIndex}`,
      "-c",
      "copy",
      "-f",
      "sup",
      "-y",
      outSup,
    ],
    { timeoutMs: SUP_EXTRACT_TIMEOUT_MS, signal }
  );
  if (ff.status !== 0 || !existsSync(outSup)) {
    const err = (ff.stderr || ff.stdout || "ffmpeg_sup_extract_failed").trim();
    throw new Error(err.slice(0, 400) || "ffmpeg_sup_extract_failed");
  }
  const st = readFileSync(outSup);
  if (st.length < 32) {
    throw new Error("ffmpeg_sup_empty");
  }
}

function findGeneratedSrt(dir: string, base: string): string | null {
  const exact = path.join(dir, `${base}.srt`);
  if (existsSync(exact)) return exact;
  try {
    const names = readdirSync(dir).filter((n) => n.toLowerCase().endsWith(".srt"));
    if (names.length === 1) return path.join(dir, names[0]!);
    const prefer = names.find((n) => n.startsWith(base));
    if (prefer) return path.join(dir, prefer);
    if (names[0]) return path.join(dir, names[0]);
  } catch {
    /* ignore */
  }
  return null;
}

/**
 * Extract PGS stream `subtitleIndex` from [inputUrl] and OCR to UTF-8 SRT.
 * Async — does not block the Node event loop.
 */
export async function ocrPgsSubtitleToSrt(
  inputUrl: string,
  subtitleIndex: number,
  language?: string,
  signal?: AbortSignal
): Promise<string> {
  const rip = resolvePgsripCommand();
  if (!rip) {
    throw new Error(
      "pgs_ocr_unavailable: install pgsrip (pip install 'pgsrip[rapidocr]') on the server"
    );
  }
  if (!isFfmpegAvailable()) {
    throw new Error("ffmpeg_missing");
  }
  if (!Number.isFinite(subtitleIndex) || subtitleIndex < 0) {
    throw new Error("bad_subtitle_index");
  }

  const dir = mkdtempSync(path.join(tmpdir(), "hc-pgs-"));
  const base = "track";
  const outSup = path.join(dir, `${base}.sup`);
  try {
    await extractSupToFile(
      inputUrl,
      Math.floor(subtitleIndex),
      outSup,
      signal
    );

    // Extracted .sup tracks are often tagged `und`; `-l eng` filters them out.
    // Prefer tesseract (system tessdata); fall back to rapidocr without -l.
    const engines = ["tesseract", "rapidocr", "auto"] as const;
    let lastErr = "pgsrip_no_srt_output";
    let text: string | null = null;
    for (const engine of engines) {
      if (signal?.aborted) throw new Error("subtitle_extract_aborted");
      const args = [
        ...rip.prefixArgs,
        "rip",
        "-f",
        "--engine",
        engine,
        "--all",
        "-w",
        "2",
        outSup,
      ];
      let run: { status: number | null; stdout: string; stderr: string };
      try {
        run = await runProcessAsync(rip.cmd, args, {
          timeoutMs: OCR_TIMEOUT_MS,
          cwd: dir,
          signal,
          env: {
            ...process.env,
            TESSDATA_PREFIX:
              process.env.TESSDATA_PREFIX ||
              "/usr/share/tesseract-ocr/5/tessdata",
          },
        });
      } catch (e) {
        lastErr = e instanceof Error ? e.message : String(e);
        continue;
      }
      const srtPath = findGeneratedSrt(dir, base);
      if (srtPath) {
        const body = readFileSync(srtPath, "utf8");
        if (
          body.trim().length >= 8 &&
          (/\d[\r\n]+\d{2}:\d{2}:\d{2}/.test(body) ||
            /\d{2}:\d{2}:\d{2},\d{3}/.test(body))
        ) {
          text = body;
          break;
        }
        lastErr = "pgsrip_srt_unparseable";
      } else if (run.status !== 0) {
        lastErr = (run.stderr || run.stdout || "pgsrip_failed")
          .toString()
          .trim()
          .slice(0, 500);
      }
    }
    if (text == null) {
      throw new Error(`pgsrip: ${lastErr}`);
    }
    void pgsripLanguageFlag(language);
    return text;
  } finally {
    try {
      rmSync(dir, { recursive: true, force: true });
    } catch {
      /* ignore */
    }
  }
}

/** Test helper: write a tiny fake SRT (not used in production). */
export function writeDebugSrtStub(dir: string, name: string, body: string): string {
  const p = path.join(dir, name);
  writeFileSync(p, body, "utf8");
  return p;
}
