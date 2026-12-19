import 'package:flutter/material.dart';

class BrowseLetterEmptyHint extends StatelessWidget {
  const BrowseLetterEmptyHint({
    super.key,
    required this.letter,
    required this.category,
  });

  final String? letter;
  final String category;

  @override
  Widget build(BuildContext context) {
    final label = letter ?? 'All';
    final noun = category == 'tv' ? 'shows' : 'titles';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              category == 'tv' ? Icons.live_tv_outlined : Icons.movie_outlined,
              size: 48,
              color: const Color(0xFF8B92A8),
            ),
            const SizedBox(height: 12),
            Text(
              'No $noun under “$label”',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (letter != null) ...[
              const SizedBox(height: 8),
              Text(
                'Tap All above to browse the full library.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
