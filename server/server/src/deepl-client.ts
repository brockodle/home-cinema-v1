const DEEPL_FREE_BASE = "https://api-free.deepl.com";
const DEEPL_PRO_BASE = "https://api.deepl.com";

export function deeplApiKeyConfigured(): boolean {
  return Boolean((process.env.DEEPL_API_KEY ?? "").trim());
}

function deeplBaseUrl(): string {
  const fromEnv = (process.env.DEEPL_API_URL ?? "").trim().replace(/\/+$/, "");
  if (fromEnv) return fromEnv;
  return DEEPL_FREE_BASE;
}

function apiKey(): string {
  const k = (process.env.DEEPL_API_KEY ?? "").trim();
  if (!k) throw new Error("deepl_not_configured");
  return k;
}

const DEEPL_MAX_BATCH = 50;

/**
 * Batch translate texts to English. Preserves order; empty strings stay empty.
 * On partial API failure returns best-effort results and logs (does not throw).
 */
export async function translateTextsToEnglish(texts: string[]): Promise<string[]> {
  if (texts.length === 0) return [];
  const out = texts.map((t) => (typeof t === "string" ? t : ""));
  const jobs: { index: number; text: string }[] = [];
  for (let i = 0; i < out.length; i++) {
    const t = out[i]!.trim();
    if (t) jobs.push({ index: i, text: t });
  }
  if (jobs.length === 0) return out;

  const key = apiKey();
  const url = `${deeplBaseUrl()}/v2/translate`;

  for (let offset = 0; offset < jobs.length; offset += DEEPL_MAX_BATCH) {
    const slice = jobs.slice(offset, offset + DEEPL_MAX_BATCH);
    try {
      const body = {
        text: slice.map((j) => j.text),
        target_lang: "EN",
      };
      const r = await fetch(url, {
        method: "POST",
        headers: {
          Authorization: `DeepL-Auth-Key ${key}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(body),
      });
      if (!r.ok) {
        const t = await r.text();
        console.warn(
          `[Home Cinema] DeepL translate failed ${r.status}: ${t.slice(0, 200)}`
        );
        continue;
      }
      const j = (await r.json()) as { translations?: { text?: string }[] };
      const rows = j?.translations;
      if (!Array.isArray(rows)) continue;
      for (let i = 0; i < slice.length; i++) {
        const translated = rows[i]?.text;
        if (typeof translated === "string" && translated.trim()) {
          out[slice[i]!.index] = translated.trim();
        }
      }
    } catch (e) {
      console.warn(
        "[Home Cinema] DeepL translate error:",
        e instanceof Error ? e.message : e
      );
    }
  }
  return out;
}
