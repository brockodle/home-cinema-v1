import 'package:flutter/material.dart';

import '../../../theme/section_accent.dart';
import '../keep_alive_tab.dart';

class LibraryHomeTab extends StatelessWidget {
  const LibraryHomeTab({
    super.key,
    required this.tabs,
    required this.child,
  });

  final TabController tabs;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ExcludeFocus(
      excluding: tabs.index != 0,
      child: KeepAliveTab(
        tabIndex: 0,
        tabs: tabs,
        child: Theme(
          data: themeForLibrarySection(Theme.of(context), LibrarySection.home),
          child: child,
        ),
      ),
    );
  }
}
