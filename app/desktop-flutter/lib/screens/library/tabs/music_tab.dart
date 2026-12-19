import 'package:flutter/material.dart';

import '../../../theme/section_accent.dart';
import '../keep_alive_tab.dart';
import '../lazy_tab.dart';

class LibraryMusicTab extends StatelessWidget {
  const LibraryMusicTab({
    super.key,
    required this.tabs,
    required this.child,
  });

  final TabController tabs;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ExcludeFocus(
      excluding: tabs.index != 4,
      child: KeepAliveTab(
        tabIndex: 4,
        tabs: tabs,
        child: LibraryLazyTab(
          tabIndex: 4,
          tabs: tabs,
          child: Theme(
            data: themeForLibrarySection(Theme.of(context), LibrarySection.music),
            child: child,
          ),
        ),
      ),
    );
  }
}
