import 'package:flutter/material.dart';

import '../theme/section_accent.dart';

/// Horizontal A–Z + `#` + All chips for library browse (movies, TV, music).
class AlphabetIndexBar extends StatelessWidget {
  const AlphabetIndexBar({
    super.key,
    required this.selectedLetter,
    required this.onSelected,
    this.accentColor,
  });

  /// `null` = All, `#` = non-alpha bucket, `A`–`Z` otherwise.
  final String? selectedLetter;
  final ValueChanged<String?> onSelected;
  final Color? accentColor;

  static const letters = [
    '#',
    'A',
    'B',
    'C',
    'D',
    'E',
    'F',
    'G',
    'H',
    'I',
    'J',
    'K',
    'L',
    'M',
    'N',
    'O',
    'P',
    'Q',
    'R',
    'S',
    'T',
    'U',
    'V',
    'W',
    'X',
    'Y',
    'Z',
  ];

  @override
  Widget build(BuildContext context) {
    final accent =
        accentColor ?? LibrarySectionTheme.of(context).accent;
    final chips = <Widget>[
      _chip(context, label: 'All', value: null, accent: accent),
      ...letters.map((l) => _chip(context, label: l, value: l, accent: accent)),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF0E1018),
        border: Border(
          bottom: BorderSide(color: accent.withValues(alpha: 0.12)),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: chips),
      ),
    );
  }

  Widget _chip(
    BuildContext context, {
    required String label,
    required String? value,
    required Color accent,
  }) {
    final selected = selectedLetter == value;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: selected ? accent.withValues(alpha: 0.22) : const Color(0xFF141820),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: () => onSelected(value),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected
                    ? accent.withValues(alpha: 0.55)
                    : const Color(0xFF2A3140),
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: selected ? accent : const Color(0xFF8B92A8),
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                fontSize: 12,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Back-compat alias for music tab imports.
typedef MusicAlphabetIndexBar = AlphabetIndexBar;
