import 'package:flutter/material.dart';

/// Keeps Home + active [TabBarView] child alive (scroll position, built subtree).
class KeepAliveTab extends StatefulWidget {
  const KeepAliveTab({
    super.key,
    required this.tabIndex,
    required this.tabs,
    required this.child,
  });

  final int tabIndex;
  final TabController tabs;
  final Widget child;

  @override
  State<KeepAliveTab> createState() => _KeepAliveTabState();
}

class _KeepAliveTabState extends State<KeepAliveTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => widget.tabIndex == 0;

  @override
  void initState() {
    super.initState();
    widget.tabs.addListener(_onTabIndexChanged);
  }

  @override
  void dispose() {
    widget.tabs.removeListener(_onTabIndexChanged);
    super.dispose();
  }

  void _onTabIndexChanged() {
    updateKeepAlive();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
