/** Minimal SRT → WebVTT for `<track src>` (browsers need WebVTT). */
export function srtToWebVtt(srt: string): string {
  const text = srt
    .replace(/^\uFEFF/, "")
    .replace(/\r\n/g, "\n")
    .replace(/\r/g, "\n")
    .trim();
  const blocks = text.split(/\n\n+/);
  const out: string[] = ["WEBVTT", ""];

  for (const block of blocks) {
    const lines = block.split("\n").filter((l) => l.length > 0);
    if (lines.length < 2) continue;
    let i = 0;
    if (/^\d+$/.test(lines[0].trim())) i = 1;
    const timeLine = lines[i]?.trim() ?? "";
    if (!timeLine.includes("-->")) continue;
    const rest = lines.slice(i + 1).map((l) => l.trimEnd());
    const body = rest.join("\n").trim();
    if (!body) continue;
    const vttTime = timeLine.replace(/,/g, ".");
    out.push(vttTime, body, "");
  }

  return out.join("\n");
}
