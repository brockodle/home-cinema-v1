import 'package:flutter/material.dart';

import '../../navigation/library_route.dart';

/// Cross-fades tab body when [tabIndex] changes (pairs with [IndexedStack]).
class LibraryTabFadeShell extends StatefulWidget {
  const LibraryTabFadeShell({
    super.key,
    required this.tabIndex,
    required this.child,
  });

  final int tabIndex;
  final Widget child;

  @override
  State<LibraryTabFadeShell> createState() => _LibraryTabFadeShellState();
}

class _LibraryTabFadeShellState extends State<LibraryTabFadeShell>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade;

  @override
  void initState() {
    super.initState();
    _fade = AnimationController(
      vsync: this,
      duration: kHomeCinemaFadeIn,
      value: 1,
    );
  }

  @override
  void didUpdateWidget(covariant LibraryTabFadeShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabIndex == widget.tabIndex) return;
    _fade.forward(from: 0);
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: CurvedAnimation(
        parent: _fade,
        curve: Curves.easeOut,
      ),
      child: widget.child,
    );
  }
}
