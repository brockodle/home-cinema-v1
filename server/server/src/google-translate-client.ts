const GOOGLE_TRANSLATE_URL =
  "https://translation.googleapis.com/language/translate/v2";

export function googleTranslateApiKeyConfigured(): boolean {
  return Boolean((process.env.GOOGLE_TRANSLATE_API_KEY ?? "").trim());
}

function apiKey(): string {
  const k = (process.env.GOOGLE_TRANSLATE_API_KEY ?? "").trim();
  if (!k) throw new Error("google_translate_not_configured");
  return k;
}

const GOOGLE_MAX_BATCH = 128;

/**
 * Batch translate texts to English via Google Cloud Translation v2.
 * Preserves order; empty strings stay empty.
 */
export async function googleTranslateTextsToEnglish(
  texts: string[]
): Promise<string[]> {
  if (texts.length === 0) return [];
  const out = texts.map((t) => (typeof t === "string" ? t : ""));
  const jobs: { index: number; text: string }[] = [];
  for (let i = 0; i < out.length; i++) {
    const t = out[i]!.trim();
    if (t) jobs.push({ index: i, text: t });
  }
  if (jobs.length === 0) return out;

  const key = apiKey();

  for (let offset = 0; offset < jobs.length; offset += GOOGLE_MAX_BATCH) {
    const slice = jobs.slice(offset, offset + GOOGLE_MAX_BATCH);
    try {
      const url = new URL(GOOGLE_TRANSLATE_URL);
      url.searchParams.set("key", key);
      const r = await fetch(url, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          q: slice.map((j) => j.text),
          target: "en",
          format: "text",
        }),
      });
      if (!r.ok) {
        const t = await r.text();
        console.warn(
          `[Home Cinema] Google Translate failed ${r.status}: ${t.slice(0, 200)}`
        );
        continue;
      }
      const j = (await r.json()) as {
        data?: { translations?: { translatedText?: string }[] };
      };
      const rows = j?.data?.translations;
      if (!Array.isArray(rows)) continue;
      for (let i = 0; i < slice.length; i++) {
        const translated = rows[i]?.translatedText;
        if (typeof translated === "string" && translated.trim()) {
          out[slice[i]!.index] = translated.trim();
        }
      }
    } catch (e) {
      console.warn(
        "[Home Cinema] Google Translate error:",
        e instanceof Error ? e.message : e
      );
    }
  }
  return out;
}
