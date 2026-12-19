import 'cast_display.dart';

/// Mirrors server [textLooksNonEnglish] in metadata-translate.ts.
final _cjkPattern = RegExp(
  r'[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\uac00-\ud7af]',
);

bool textLooksNonEnglish(String text, [String? originalLanguage]) {
  final t = text.trim();
  if (t.isEmpty) return false;
  final lang = (originalLanguage ?? '').trim().toLowerCase();
  if (lang.isNotEmpty && lang != 'en' && !lang.startsWith('en-')) {
    return true;
  }
  return textContentLooksNonEnglish(t);
}

/// Content-only heuristic for UI: ignore [originalLanguage] so English show
/// titles do not imply translation when episode/description text is English.
bool textContentLooksNonEnglish(String text) {
  final t = text.trim();
  if (t.isEmpty) return false;
  final cjk = _cjkPattern.allMatches(t).length;
  if (cjk >= 2 && cjk / t.length >= 0.15) return true;
  if (cjk >= 1 && t.length <= 12) return true;
  return false;
}

String? catalogOriginalLanguage(Map<String, dynamic> item) {
  for (final key in ['original_language', 'originalLanguage']) {
    final v = item[key];
    if (v is String && v.trim().isNotEmpty) return v.trim();
  }
  return null;
}

const _tvTranslationTextKeys = [
  'episodeTitle',
  'episodeOverview',
  'episode_overview',
  'overview',
  'tagline',
];

const _movieTranslationTextKeys = [
  'title',
  'tagline',
  'overview',
];

bool _fieldsNeedEnglishTranslation(
  Map<String, dynamic> item,
  List<String> keys,
) {
  for (final key in keys) {
    final v = item[key];
    if (v is String && textContentLooksNonEnglish(v)) return true;
  }
  return false;
}

/// True when catalog text fields likely need English translation.
bool catalogItemNeedsEnglishTranslation(Map<String, dynamic> item) {
  if (metaLooksLikeTv(item)) {
    return _fieldsNeedEnglishTranslation(item, _tvTranslationTextKeys);
  }
  if (metaLooksLikeMovie(item)) {
    return _fieldsNeedEnglishTranslation(item, _movieTranslationTextKeys);
  }
  return _fieldsNeedEnglishTranslation(item, [
    ..._tvTranslationTextKeys,
    'title',
  ]);
}
