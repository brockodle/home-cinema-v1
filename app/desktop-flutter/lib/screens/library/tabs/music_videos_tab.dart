import 'package:flutter/material.dart';

import '../../../theme/section_accent.dart';
import '../keep_alive_tab.dart';
import '../lazy_tab.dart';

class LibraryMusicVideosTab extends StatelessWidget {
  const LibraryMusicVideosTab({
    super.key,
    required this.tabs,
    required this.child,
  });

  final TabController tabs;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ExcludeFocus(
      excluding: tabs.index != 3,
      child: KeepAliveTab(
        tabIndex: 3,
        tabs: tabs,
        child: LibraryLazyTab(
          tabIndex: 3,
          tabs: tabs,
          child: Theme(
            data: themeForLibrarySection(
              Theme.of(context),
              LibrarySection.musicVideo,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
