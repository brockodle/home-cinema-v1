/// Minimal SRT cue list for muxed-subtitle overlay (timeline sync).
class SrtCue {
  const SrtCue({
    required this.start,
    required this.end,
    required this.text,
  });

  final Duration start;
  final Duration end;
  final String text;
}

Duration _dur(int h, int mi, int s, int ms) =>
    Duration(hours: h, minutes: mi, seconds: s, milliseconds: ms);

/// Parse SRT file contents into ordered cues. Ignores malformed blocks.
List<SrtCue> parseSrt(String raw) {
  final lines = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
  final out = <SrtCue>[];
  var i = 0;
  while (i < lines.length) {
    while (i < lines.length && lines[i].trim().isEmpty) {
      i++;
    }
    if (i >= lines.length) break;
    /* Optional index line (digits). */
    if (RegExp(r'^\d+\s*$').hasMatch(lines[i].trim())) {
      i++;
    }
    if (i >= lines.length) break;
    final timeLine = lines[i].trim();
    i++;
    final tm = RegExp(
      r'^(\d{2}):(\d{2}):(\d{2})[,.](\d{3})\s*-->\s*(\d{2}):(\d{2}):(\d{2})[,.](\d{3})',
    ).firstMatch(timeLine);
    if (tm == null) {
      continue;
    }
    int g(int x) => int.parse(tm.group(x)!);
    final start = _dur(g(1), g(2), g(3), g(4));
    final end = _dur(g(5), g(6), g(7), g(8));
    final textBuf = StringBuffer();
    while (i < lines.length && lines[i].trim().isNotEmpty) {
      if (textBuf.isNotEmpty) textBuf.writeln();
      textBuf.write(lines[i]);
      i++;
    }
    final text = textBuf.toString().trim();
    if (text.isNotEmpty && end > start) {
      out.add(SrtCue(start: start, end: end, text: text));
    }
    while (i < lines.length && lines[i].trim().isEmpty) {
      i++;
    }
  }
  out.sort((a, b) => a.start.compareTo(b.start));
  return out;
}

/// Active cue text at [position], or null.
String? cueTextAt(List<SrtCue> cues, Duration position) {
  if (cues.isEmpty) return null;
  var lo = 0;
  var hi = cues.length - 1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    final c = cues[mid];
    if (position < c.start) {
      hi = mid - 1;
    } else if (position >= c.end) {
      lo = mid + 1;
    } else {
      return c.text;
    }
  }
  return null;
}
