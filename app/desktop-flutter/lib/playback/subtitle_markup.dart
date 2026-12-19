import 'package:flutter/material.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

Color? _tryParseHtmlColor(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  if (s.startsWith('#')) {
    var hex = s.substring(1);
    if (hex.length == 3) {
      hex = hex.split('').map((c) => '$c$c').join();
    }
    if (hex.length == 6) {
      final v = int.tryParse(hex, radix: 16);
      if (v != null) return Color(0xff000000 | v);
    }
    if (hex.length == 8) {
      final v = int.tryParse(hex, radix: 16);
      if (v != null) return Color(v);
    }
  }
  return null;
}

List<InlineSpan> _domNodesToSpans(List<dom.Node> nodes, TextStyle base) {
  final out = <InlineSpan>[];
  for (final n in nodes) {
    final s = _nodeToSpan(n, base);
    if (s != null) out.add(s);
  }
  return out;
}

InlineSpan? _nodeToSpan(dom.Node n, TextStyle base) {
  if (n is dom.Text) {
    final t = n.text;
    if (t.isEmpty) return null;
    return TextSpan(text: t, style: base);
  }
  if (n is dom.Element) {
    final tag = n.localName?.toLowerCase() ?? '';
    if (tag == 'br') {
      return TextSpan(text: '\n', style: base);
    }
    var merged = base;
    if (tag == 'b' || tag == 'strong') {
      merged = merged.merge(const TextStyle(fontWeight: FontWeight.w700));
    }
    if (tag == 'i' || tag == 'em') {
      merged = merged.merge(const TextStyle(fontStyle: FontStyle.italic));
    }
    if (tag == 'u') {
      merged = merged.merge(
        TextStyle(
          decoration: TextDecoration.underline,
          decorationColor: merged.color,
        ),
      );
    }
    if (tag == 'font') {
      final c = n.attributes['color'];
      if (c != null && c.trim().isNotEmpty) {
        final col = _tryParseHtmlColor(c);
        if (col != null) merged = merged.copyWith(color: col);
      }
    }
    final children = _domNodesToSpans(n.nodes, merged);
    if (children.isEmpty) return null;
    if (tag == 'span' ||
        tag == 'div' ||
        tag == 'p' ||
        tag == 'font' ||
        tag == 'b' ||
        tag == 'strong' ||
        tag == 'i' ||
        tag == 'em' ||
        tag == 'u') {
      return TextSpan(children: children, style: merged);
    }
    return TextSpan(children: children, style: base);
  }
  return null;
}

/// One SRT cue line / fragment: common `<i>`, `<b>`, `<br>`, entities → [InlineSpan]s.
List<InlineSpan> subtitleHtmlLineToSpans(String line, TextStyle base) {
  final trimmed = line.replaceAll('\r', '');
  if (trimmed.isEmpty) return [TextSpan(text: '', style: base)];
  // Plain OCR / most SubDL lines have no tags — skip html package parse.
  if (!trimmed.contains('<')) {
    return [TextSpan(text: trimmed, style: base)];
  }
  try {
    final frag = html_parser.parseFragment(trimmed);
    final spans = _domNodesToSpans(frag.nodes, base);
    return spans.isEmpty ? [TextSpan(text: trimmed, style: base)] : spans;
  } catch (_) {
    return [TextSpan(text: trimmed, style: base)];
  }
}

/// Full cue text (may include `\n`) → flat spans for [Text.rich].
List<InlineSpan> subtitleSrtBlockToSpans(String raw, TextStyle base) {
  final norm = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (!norm.contains('<')) {
    return [TextSpan(text: norm, style: base)];
  }
  final lines = norm.split('\n');
  final out = <InlineSpan>[];
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) {
      out.add(TextSpan(text: '\n', style: base));
    }
    out.addAll(subtitleHtmlLineToSpans(lines[i], base));
  }
  if (out.isEmpty) {
    return [TextSpan(text: '', style: base)];
  }
  return out;
}
