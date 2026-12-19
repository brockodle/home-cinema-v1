import 'package:flutter/material.dart';

import '../../../theme/section_accent.dart';
import '../keep_alive_tab.dart';

class LibraryMoviesTab extends StatelessWidget {
  const LibraryMoviesTab({
    super.key,
    required this.tabs,
    required this.child,
  });

  final TabController tabs;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ExcludeFocus(
      excluding: tabs.index != 1,
      child: KeepAliveTab(
        tabIndex: 1,
        tabs: tabs,
        child: Theme(
          data: themeForLibrarySection(Theme.of(context), LibrarySection.movies),
          child: child,
        ),
      ),
    );
  }
}
