import 'package:flutter/material.dart';

/// Defers building [child] until this tab is selected at least once.
///
/// Inactive tabs stay as [SizedBox.shrink] so IndexedStack does not mount
/// heavy grids (music, music videos, photos) in the background.
class LibraryLazyTab extends StatefulWidget {
  const LibraryLazyTab({
    super.key,
    required this.tabIndex,
    required this.tabs,
    required this.child,
  });

  final int tabIndex;
  final TabController tabs;
  final Widget child;

  @override
  State<LibraryLazyTab> createState() => _LibraryLazyTabState();
}

class _LibraryLazyTabState extends State<LibraryLazyTab>
    with AutomaticKeepAliveClientMixin {
  bool _activated = false;

  @override
  bool get wantKeepAlive => _activated;

  @override
  void initState() {
    super.initState();
    _activated = widget.tabs.index == widget.tabIndex;
    widget.tabs.addListener(_onTabIndexChanged);
  }

  @override
  void didUpdateWidget(covariant LibraryLazyTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabs != widget.tabs) {
      oldWidget.tabs.removeListener(_onTabIndexChanged);
      widget.tabs.addListener(_onTabIndexChanged);
    }
    if (widget.tabs.index == widget.tabIndex) {
      _activate();
    }
  }

  @override
  void dispose() {
    widget.tabs.removeListener(_onTabIndexChanged);
    super.dispose();
  }

  void _onTabIndexChanged() {
    if (widget.tabs.index == widget.tabIndex) {
      _activate();
    }
  }

  void _activate() {
    if (_activated) return;
    setState(() => _activated = true);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (!_activated) return const SizedBox.shrink();
    return widget.child;
  }
}
