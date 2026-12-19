import 'package:flutter/material.dart';

import '../../../theme/section_accent.dart';
import '../keep_alive_tab.dart';

class LibraryTvTab extends StatelessWidget {
  const LibraryTvTab({
    super.key,
    required this.tabs,
    required this.child,
  });

  final TabController tabs;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ExcludeFocus(
      excluding: tabs.index != 2,
      child: KeepAliveTab(
        tabIndex: 2,
        tabs: tabs,
        child: Theme(
          data: themeForLibrarySection(Theme.of(context), LibrarySection.tv),
          child: child,
        ),
      ),
    );
  }
}
