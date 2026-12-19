/** SRT cue list for overlay / WebVTT conversion (Flutter srt_cues.dart). */

export type SrtCue = {
  startMs: number;
  endMs: number;
  text: string;
};

function parseTs(h: number, mi: number, s: number, ms: number): number {
  return ((h * 60 + mi) * 60 + s) * 1000 + ms;
}

/** Parse SRT file contents into ordered cues. */
export function parseSrt(raw: string): SrtCue[] {
  const lines = raw
    .replace(/^\uFEFF/, '')
    .replace(/\r\n/g, '\n')
    .replace(/\r/g, '\n')
    .split('\n');
  const out: SrtCue[] = [];
  let i = 0;
  while (i < lines.length) {
    while (i < lines.length && lines[i]!.trim() === '') i++;
    if (i >= lines.length) break;
    if (/^\d+\s*$/.test(lines[i]!.trim())) i++;
    if (i >= lines.length) break;
    const timeLine = lines[i]!.trim();
    i++;
    const tm =
      /^(\d{2}):(\d{2}):(\d{2})[,.](\d{3})\s*-->\s*(\d{2}):(\d{2}):(\d{2})[,.](\d{3})/.exec(
        timeLine
      );
    if (!tm) continue;
    const startMs = parseTs(+tm[1]!, +tm[2]!, +tm[3]!, +tm[4]!);
    const endMs = parseTs(+tm[5]!, +tm[6]!, +tm[7]!, +tm[8]!);
    const buf: string[] = [];
    while (i < lines.length && lines[i]!.trim() !== '') {
      buf.push(lines[i]!);
      i++;
    }
    const text = buf.join('\n').trim();
    if (text && endMs > startMs) {
      out.push({ startMs, endMs, text });
    }
    while (i < lines.length && lines[i]!.trim() === '') i++;
  }
  out.sort((a, b) => a.startMs - b.startMs);
  return out;
}

/** Active cue text at position (seconds), or null. */
export function cueTextAt(cues: SrtCue[], positionSec: number): string | null {
  if (!cues.length) return null;
  const pos = Math.max(0, positionSec) * 1000;
  let lo = 0;
  let hi = cues.length - 1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    const c = cues[mid]!;
    if (pos < c.startMs) hi = mid - 1;
    else if (pos >= c.endMs) lo = mid + 1;
    else return c.text;
  }
  return null;
}

/** Client-side SRT → WebVTT for HTML5 &lt;track&gt;. */
export function srtToWebVtt(srt: string): string {
  const text = srt
    .replace(/^\uFEFF/, '')
    .replace(/\r\n/g, '\n')
    .replace(/\r/g, '\n')
    .trim();
  const blocks = text.split(/\n\n+/);
  const out: string[] = ['WEBVTT', ''];
  for (const block of blocks) {
    const lines = block.split('\n').filter((l) => l.length > 0);
    if (lines.length < 2) continue;
    let i = 0;
    if (/^\d+$/.test(lines[0]!.trim())) i = 1;
    const timeLine = lines[i]?.trim() ?? '';
    if (!timeLine.includes('-->')) continue;
    const rest = lines.slice(i + 1).map((l) => l.trimEnd());
    const body = rest.join('\n').trim();
    if (!body) continue;
    out.push(timeLine.replace(/,/g, '.'), body, '');
  }
  return out.join('\n');
}

export function srtToVttBlobUrl(srt: string): string {
  const vtt = srtToWebVtt(srt);
  const blob = new Blob([vtt], { type: 'text/vtt' });
  return URL.createObjectURL(blob);
}
