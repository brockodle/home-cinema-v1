/// How to interpret common SD storage frames (720×480 etc.) when libVLC does not
/// expose display aspect ratio in Dart.
enum HomeCinemaSdAspectMode {
  /// Prefer classic 4:3 TV / DVD (safe for SpongeBob-style masters).
  auto,
  /// Force 4:3 — SD uses pixel aspect; HD / Blu-ray center-crops side bars.
  tv43,
  /// Force 16:9 anamorphic (widescreen SD DVD).
  widescreen169,
}

/// Extra context to disambiguate SD storage frames in [HomeCinemaSdAspectMode.auto].
enum HomeCinemaSdAutoHint {
  unknown,
  tv43Likely,
  widescreen169Likely,
}
