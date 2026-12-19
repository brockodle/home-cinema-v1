import 'package:flutter/material.dart';

class BrowsePagerFooter extends StatelessWidget {
  const BrowsePagerFooter({
    super.key,
    required this.offset,
    required this.pageCount,
    required this.total,
    required this.hasMore,
    required this.loading,
    required this.pageStep,
    required this.onPrev,
    required this.onNext,
    this.accentColor,
    this.showPagerControls = true,
  });

  final int offset;
  final int pageCount;
  final int total;
  final bool hasMore;
  final bool loading;
  final int pageStep;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final Color? accentColor;
  final bool showPagerControls;

  @override
  Widget build(BuildContext context) {
    if (total <= 0 && !loading) return const SizedBox.shrink();
    final accent = accentColor ?? Theme.of(context).colorScheme.primary;
    final lo = total <= 0 ? 0 : offset + 1;
    final hi = total <= 0 ? 0 : (offset + pageCount).clamp(0, total);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF0E1018),
        border: Border(
          top: BorderSide(color: accent.withValues(alpha: 0.12)),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Row(
          children: [
            Text(
              total <= 0 ? 'Loading…' : '$lo–$hi of $total',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
            if (showPagerControls) ...[
              const Spacer(),
              OutlinedButton.icon(
                onPressed: loading || offset <= 0 ? null : onPrev,
                icon: const Icon(Icons.chevron_left, size: 18),
                label: const Text('Previous'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: accent,
                  side: BorderSide(color: accent.withValues(alpha: 0.45)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: loading || !hasMore ? null : onNext,
                icon: const Icon(Icons.chevron_right, size: 18),
                label: const Text('Next'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: accent,
                  side: BorderSide(color: accent.withValues(alpha: 0.45)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
