import 'package:flutter/material.dart';

import '../../theme/app_typography.dart';
import 'home_hub_metrics.dart';

/// Horizontal shelf with Oxanium header and optional trailing actions.
class MediaShelf extends StatelessWidget {
  const MediaShelf({
    super.key,
    required this.title,
    required this.child,
    this.actions,
    this.belowTitle,
    this.height,
    this.padding,
  });

  final String title;
  final Widget child;
  final List<Widget>? actions;
  final Widget? belowTitle;
  final double? height;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final pad = padding ??
        const EdgeInsets.fromLTRB(
          HomeHubMetrics.pagePaddingH,
          32,
          0,
          16,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            pad.left,
            pad.top,
            HomeHubMetrics.pagePaddingH,
            belowTitle != null ? 8 : 20,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    title,
                    style: homeCinemaDisplayStyle(
                      fontSize: HomeHubMetrics.sectionTitleSize,
                      fontWeight: FontWeight.w500,
                      color: onSurface,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const Spacer(),
                  if (actions != null) ...actions!,
                ],
              ),
              if (belowTitle != null) ...[
                const SizedBox(height: 8),
                belowTitle!,
              ],
            ],
          ),
        ),
        if (height != null)
          SizedBox(height: height, child: child)
        else
          child,
      ],
    );
  }
}
