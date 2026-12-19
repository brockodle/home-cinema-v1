import 'package:flutter/material.dart';

import '../../navigation/library_section_bridge.dart';
import '../../input/browse_focus_tile.dart';
import '../../theme/app_typography.dart';
import '../../theme/section_accent.dart';

/// Left navigation drawer — fixed section order with in-place active styling.
class LibraryNavDrawer extends StatefulWidget {
  const LibraryNavDrawer({
    super.key,
    required this.controller,
    required this.showPhotosLink,
    required this.onSectionSelected,
    this.embedInDrawer = true,
    this.onClose,
    this.onCloseAsync,
    this.onAccountSettings,
  });

  final TabController controller;
  final bool showPhotosLink;
  final ValueChanged<int> onSectionSelected;
  /// When false, renders panel content only (for overlay host).
  final bool embedInDrawer;
  final VoidCallback? onClose;
  /// Await drawer close animation before switching tabs (overlay mode).
  final Future<void> Function()? onCloseAsync;
  final VoidCallback? onAccountSettings;

  static const _entries = <(int, LibrarySection, String, IconData)>[
    (0, LibrarySection.home, 'Home', Icons.home_outlined),
    (1, LibrarySection.movies, 'Movies', Icons.movie_outlined),
    (2, LibrarySection.tv, 'TV', Icons.live_tv_outlined),
    (3, LibrarySection.musicVideo, 'Videos', Icons.music_video_outlined),
    (4, LibrarySection.music, 'Music', Icons.library_music_outlined),
    (5, LibrarySection.games, 'Games', Icons.sports_esports_outlined),
    (6, LibrarySection.photos, 'Photos', Icons.photo_library_outlined),
  ];

  @override
  State<LibraryNavDrawer> createState() => _LibraryNavDrawerState();
}

class _LibraryNavDrawerState extends State<LibraryNavDrawer> {
  late int _activeIndex;

  @override
  void initState() {
    super.initState();
    _activeIndex = widget.controller.index;
    widget.controller.addListener(_onTabIndexChanged);
  }

  @override
  void didUpdateWidget(covariant LibraryNavDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTabIndexChanged);
      _activeIndex = widget.controller.index;
      widget.controller.addListener(_onTabIndexChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTabIndexChanged);
    super.dispose();
  }

  void _onTabIndexChanged() {
    if (widget.controller.indexIsChanging) return;
    final next = widget.controller.index;
    if (_activeIndex == next) return;
    setState(() => _activeIndex = next);
  }

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final panel = SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
            child: Text(
              'Home Cinema',
              style: homeCinemaDisplayStyle(
                fontSize: 22,
                color: onSurface,
              ),
            ),
          ),
          const Divider(height: 1, color: Color(0x22FFFFFF)),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                for (final (index, section, label, icon)
                    in LibraryNavDrawer._entries)
                  if (index != 6 || widget.showPhotosLink)
                    _NavRow(
                      index: index,
                      section: section,
                      label: label,
                      icon: icon,
                      active: _activeIndex == index,
                      onTap: () async {
                        if (widget.embedInDrawer) {
                          Navigator.pop(context);
                        } else if (widget.onCloseAsync != null) {
                          await widget.onCloseAsync!();
                        } else {
                          widget.onClose?.call();
                        }
                        LibrarySectionBridge.instance.popDetailRoutes();
                        if (widget.controller.index != index) {
                          widget.controller.animateTo(index);
                        }
                        widget.onSectionSelected(index);
                      },
                    ),
              ],
            ),
          ),
          if (widget.onAccountSettings != null) ...[
            const Divider(height: 1, color: Color(0x22FFFFFF)),
            ListTile(
              leading: const Icon(Icons.manage_accounts_outlined),
              title: const Text('Account & server'),
              onTap: () async {
                if (widget.embedInDrawer) {
                  Navigator.pop(context);
                } else if (widget.onCloseAsync != null) {
                  await widget.onCloseAsync!();
                } else {
                  widget.onClose?.call();
                }
                widget.onAccountSettings!();
              },
            ),
          ],
        ],
      ),
    );
    if (!widget.embedInDrawer) return panel;
    return Drawer(
      backgroundColor: const Color(0xFF141820),
      child: panel,
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.index,
    required this.section,
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final int index;
  final LibrarySection section;
  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = section.accent;
    final fg = active ? accent : Theme.of(context).colorScheme.onSurfaceVariant;
    return BrowseFocusTile(
      onActivate: onTap,
      child: Material(
        color: active ? accent.withValues(alpha: 0.14) : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Row(
            children: [
              Container(
                width: 4,
                height: 44,
                color: active ? accent : Colors.transparent,
              ),
              const SizedBox(width: 12),
              Icon(icon, size: 22, color: fg),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  style: homeCinemaDisplayStyle(
                    fontSize: 15,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: fg,
                  ),
                ),
              ),
              const SizedBox(width: 16),
            ],
          ),
        ),
      ),
    );
  }
}

String librarySectionTitle(int tabIndex) {
  switch (tabIndex) {
    case 1:
      return 'Movies';
    case 2:
      return 'TV';
    case 3:
      return 'Music Videos';
    case 4:
      return 'Music';
    case 5:
      return 'Games';
    case 6:
      return 'Photos';
    default:
      return 'Home Cinema';
  }
}
