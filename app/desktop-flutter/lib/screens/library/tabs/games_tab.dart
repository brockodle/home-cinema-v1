import 'package:flutter/material.dart';

import '../../../theme/section_accent.dart';
import '../keep_alive_tab.dart';

class LibraryGamesTab extends StatelessWidget {
  const LibraryGamesTab({
    super.key,
    required this.tabs,
    required this.child,
  });

  final TabController tabs;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ExcludeFocus(
      excluding: tabs.index != 5,
      child: KeepAliveTab(
        tabIndex: 5,
        tabs: tabs,
        child: Theme(
          data: themeForLibrarySection(Theme.of(context), LibrarySection.games),
          child: child,
        ),
      ),
    );
  }
}
