import 'package:flutter/material.dart';

import '../../ui/loading/fade_shell_scaffold.dart';

/// Thin library chrome: static backdrop + body slot.
class LibraryShell extends StatelessWidget {
  const LibraryShell({
    super.key,
    required this.bodyTopInset,
    required this.body,
  });

  final double bodyTopInset;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const Positioned.fill(
          child: ColoredBox(color: kHomeCinemaShellBackground),
        ),
        Positioned.fill(
          child: RepaintBoundary(
            child: Padding(
              padding: EdgeInsets.only(top: bodyTopInset),
              child: body,
            ),
          ),
        ),
      ],
    );
  }
}
