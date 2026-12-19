typedef VdfValue = Object;
typedef VdfObject = Map<String, VdfValue>;

int _skipWs(String s, int i) {
  while (i < s.length && RegExp(r'\s').hasMatch(s[i])) {
    i++;
  }
  return i;
}

({String value, int next}) _readQuotedString(String s, int i) {
  if (s[i] != '"') throw FormatException('Expected quote at $i');
  final buf = StringBuffer();
  i++;
  while (i < s.length) {
    final ch = s[i];
    if (ch == r'\' && i + 1 < s.length) {
      buf.write(s[i + 1]);
      i += 2;
      continue;
    }
    if (ch == '"') return (value: buf.toString(), next: i + 1);
    buf.write(ch);
    i++;
  }
  throw const FormatException('Unterminated quoted string');
}

({String value, int next}) _readToken(String s, int i) {
  i = _skipWs(s, i);
  if (s[i] == '"') return _readQuotedString(s, i);
  final start = i;
  while (i < s.length && !RegExp(r'\s').hasMatch(s[i]) && s[i] != '{') {
    i++;
  }
  final value = s.substring(start, i);
  if (value.isEmpty) throw FormatException('Empty token at $i');
  return (value: value, next: i);
}

({VdfObject obj, int next}) _parseObject(String s, int i) {
  i = _skipWs(s, i);
  if (s[i] != '{') throw FormatException('Expected { at $i');
  i++;
  final obj = <String, VdfValue>{};
  while (i < s.length) {
    i = _skipWs(s, i);
    if (i >= s.length) break;
    if (s[i] == '}') return (obj: obj, next: i + 1);
    final keyTok = _readToken(s, i);
    i = _skipWs(s, keyTok.next);
    if (i < s.length && s[i] == '{') {
      final nested = _parseObject(s, i);
      obj[keyTok.value] = nested.obj;
      i = nested.next;
      continue;
    }
    final valTok = _readToken(s, i);
    obj[keyTok.value] = valTok.value;
    i = valTok.next;
  }
  throw const FormatException('Unclosed VDF object');
}

VdfObject parseVdf(String text) {
  final trimmed = text.replaceFirst('\uFEFF', '').trim();
  if (trimmed.isEmpty) return {};
  var i = _skipWs(trimmed, 0);
  final rootKey = _readToken(trimmed, i);
  i = _skipWs(trimmed, rootKey.next);
  final parsed = _parseObject(trimmed, i);
  return {rootKey.value: parsed.obj};
}

VdfObject vdfRootInner(VdfObject parsed) {
  if (parsed.length == 1) {
    final inner = parsed.values.first;
    if (inner is Map<String, VdfValue>) return inner;
  }
  return parsed;
}

String? vdfChildString(VdfObject? obj, String key) {
  if (obj == null) return null;
  final v = obj[key];
  return v is String ? v : null;
}

VdfObject? vdfChildObject(VdfObject? obj, String key) {
  if (obj == null) return null;
  final v = obj[key];
  if (v is Map<String, VdfValue>) return v;
  return null;
}
