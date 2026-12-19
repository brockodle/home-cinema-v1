import {
  deeplApiKeyConfigured,
  translateTextsToEnglish as deeplTranslateTextsToEnglish,
} from "./deepl-client.js";
import {
  googleTranslateApiKeyConfigured,
  googleTranslateTextsToEnglish,
} from "./google-translate-client.js";

export type MachineTranslateProvider = "google" | "deepl" | "none";

export function googleTranslateConfigured(): boolean {
  return googleTranslateApiKeyConfigured();
}

export function metadataMachineTranslateConfigured(): boolean {
  return googleTranslateApiKeyConfigured() || deeplApiKeyConfigured();
}

export function metadataMachineTranslateProvider(): MachineTranslateProvider {
  if (googleTranslateApiKeyConfigured()) return "google";
  if (deeplApiKeyConfigured()) return "deepl";
  return "none";
}

/**
 * Machine-translate batch to English. Google is preferred when configured;
 * DeepL is used as a legacy fallback.
 */
export async function machineTranslateTextsToEnglish(
  texts: string[]
): Promise<{ texts: string[]; provider: MachineTranslateProvider }> {
  if (googleTranslateApiKeyConfigured()) {
    return {
      texts: await googleTranslateTextsToEnglish(texts),
      provider: "google",
    };
  }
  if (deeplApiKeyConfigured()) {
    return {
      texts: await deeplTranslateTextsToEnglish(texts),
      provider: "deepl",
    };
  }
  throw new Error("machine_translate_not_configured");
}
