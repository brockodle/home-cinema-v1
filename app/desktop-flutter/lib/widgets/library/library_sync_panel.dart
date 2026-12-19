import 'package:flutter/material.dart';

import '../../catalog/library_activity_controller.dart';
import '../../catalog/library_activity_progress.dart';
import '../../catalog/library_status_controller.dart';
import '../../theme/app_typography.dart';
import 'radial_activity_indicator.dart';

/// Sync / pause / rebuild controls for the unified library sync panel.
class LibrarySyncPanelControls {
  const LibrarySyncPanelControls({
    required this.loading,
    required this.refreshDisabled,
    this.serverBackgroundPaused = false,
    required this.syncTooltip,
    required this.refreshTooltip,
    this.serverStatus,
    this.onTogglePause,
    this.onSync,
    this.onJellyfinSync,
    this.onRefresh,
    this.statusLabel,
  });

  final bool loading;
  final bool refreshDisabled;
  /// Snapshot when [serverStatus] is null.
  final bool serverBackgroundPaused;
  /// When set, pause/play icon reads [LibraryStatusController.serverBackgroundPaused] live.
  final LibraryStatusController? serverStatus;
  final String syncTooltip;
  final String refreshTooltip;
  final VoidCallback? onTogglePause;
  final VoidCallback? onSync;
  final VoidCallback? onJellyfinSync;
  final VoidCallback? onRefresh;
  final String? statusLabel;

  bool get effectiveServerPaused =>
      serverStatus?.serverBackgroundPaused ?? serverBackgroundPaused;
}

/// Bottom-right unified card for library sync activity and controls.
///
/// Place inside [Stack] + [Positioned]. Listens to [rebuildListenable] locally
/// so the [Positioned] child type stays stable across status polls.
class LibrarySyncPanel extends StatefulWidget {
  const LibrarySyncPanel({
    super.key,
    required this.rebuildListenable,
    required this.itemsBuilder,
    required this.controls,
  });

  final Listenable rebuildListenable;
  final List<LibraryActivityItem> Function() itemsBuilder;
  final LibrarySyncPanelControls controls;

  @override
  State<LibrarySyncPanel> createState() => _LibrarySyncPanelState();
}

class _LibrarySyncPanelState extends State<LibrarySyncPanel> {
  bool _detailExpanded = false;
  String? _trackedPrimaryJobId;

  static const _uiScale = 1.33;
  static const _visualSize = 20.0 * _uiScale;
  static const _panelFill = Color(0xD9181C24);
  static const _panelBorder = Color(0x55FFFFFF);
  static const _iconColor = Color(0xFFE8EAED);
  static const _mutedText = Color(0xFFB4BBC8);
  static const _cornerRadius = 6.0 * _uiScale;
  static const _detailMaxWidth = 280.0 * _uiScale;
  static const _idleLabelMaxWidth = 180.0 * _uiScale;

  @override
  void initState() {
    super.initState();
    widget.rebuildListenable.addListener(_onExternalRebuild);
  }

  @override
  void didUpdateWidget(covariant LibrarySyncPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rebuildListenable != widget.rebuildListenable) {
      oldWidget.rebuildListenable.removeListener(_onExternalRebuild);
      widget.rebuildListenable.addListener(_onExternalRebuild);
    }
    _syncJobTracking(widget.itemsBuilder());
  }

  @override
  void dispose() {
    widget.rebuildListenable.removeListener(_onExternalRebuild);
    super.dispose();
  }

  void _onExternalRebuild() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _syncJobTracking(widget.itemsBuilder()));
    });
  }

  void _syncJobTracking(List<LibraryActivityItem> items) {
    LibraryActivityItem? primary;
    for (final item in items) {
      if (item.active) {
        primary = item;
        break;
      }
    }
    if (primary != null && primary.id != _trackedPrimaryJobId) {
      _trackedPrimaryJobId = primary.id;
      _detailExpanded = false;
    } else if (primary == null) {
      _trackedPrimaryJobId = null;
      _detailExpanded = false;
    }
  }

  LibraryActivityItem? _primaryJob(List<LibraryActivityItem> items) {
    for (final item in items) {
      if (item.active) return item;
    }
    return null;
  }

  LibraryActivityItem? _idleChip(List<LibraryActivityItem> items) {
    for (final item in items) {
      if (!item.active) return item;
    }
    return null;
  }

  static Color _accentColor(Color accent, {required bool active}) {
    if (active) return accent;
    return _iconColor;
  }

  void _onPanelTap() {
    setState(() => _detailExpanded = true);
  }

  void _onDismissDetail() {
    setState(() => _detailExpanded = false);
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.itemsBuilder();
    final controls = widget.controls;
    final primary = _primaryJob(items);
    final idle = _idleChip(items);
    final active = primary != null;
    final accent = _accentColor(
      primary?.accent ?? idle?.accent ?? _iconColor,
      active: active,
    );
    final showDetailStrip =
        active && _detailExpanded && primary != null;
    final displayDetail =
        primary != null ? libraryActivityDisplayDetail(primary) : null;
    final iconColor = active ? accent : _iconColor;
    final labelColor = active ? Colors.white : _mutedText;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (showDetailStrip && primary != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: _panelFill,
                borderRadius: BorderRadius.circular(_cornerRadius),
                border: Border.all(color: _panelBorder),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 6, 4),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: _detailMaxWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        primary.label,
                        textAlign: TextAlign.right,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: homeCinemaBodyStyle(
                          fontSize: 11 * _uiScale,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                      if (displayDetail != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          displayDetail,
                          textAlign: TextAlign.right,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: homeCinemaBodyStyle(
                            fontSize: 10 * _uiScale,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                      if (primary.onStop != null) ...[
                        const SizedBox(height: 2),
                        TextButton(
                          onPressed: primary.onStop,
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            foregroundColor: _mutedText,
                          ),
                          child: Text(
                            'Stop',
                            style: TextStyle(fontSize: 11 * _uiScale),
                          ),
                        ),
                      ],
                      Align(
                        alignment: Alignment.centerRight,
                        child: IconButton(
                          onPressed: _onDismissDetail,
                          icon: Icon(Icons.close, size: 14 * _uiScale, color: _mutedText),
                          padding: EdgeInsets.zero,
                          constraints: BoxConstraints(
                            minWidth: 24 * _uiScale,
                            minHeight: 24 * _uiScale,
                          ),
                          tooltip: 'Dismiss detail',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        GestureDetector(
          onTap: active && !_detailExpanded ? _onPanelTap : null,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: _panelFill,
              borderRadius: BorderRadius.circular(_cornerRadius),
              border: Border.all(color: _panelBorder),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 12,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(_cornerRadius - 1),
              child: IntrinsicHeight(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (active)
                      ColoredBox(
                        color: accent,
                        child: const SizedBox(width: 3),
                      ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        active ? 8 * _uiScale : 10 * _uiScale,
                        8 * _uiScale,
                        10 * _uiScale,
                        6 * _uiScale,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              SizedBox(
                                width: _visualSize,
                                height: _visualSize,
                                child: active && primary != null
                                    ? RadialActivityIndicator(
                                        progress: primary.progress,
                                        color: accent,
                                        size: _visualSize,
                                        strokeWidth: 1.5,
                                      )
                                    : Icon(
                                        Icons.inventory_2_outlined,
                                        color: iconColor,
                                        size: _visualSize,
                                      ),
                              ),
                              if (!active && idle != null) ...[
                                const SizedBox(width: 8),
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: _idleLabelMaxWidth,
                                  ),
                                  child: Text(
                                    idle.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: homeCinemaBodyStyle(
                                      fontSize: 10 * _uiScale,
                                      color: labelColor,
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(width: 8),
                              _PanelControls(
                                controls: controls,
                                iconColor: iconColor,
                              ),
                            ],
                          ),
                          if (controls.statusLabel != null) ...[
                            const SizedBox(height: 3),
                            Text(
                              controls.statusLabel!,
                              style: homeCinemaBodyStyle(
                                fontSize: 8 * _uiScale,
                                color: _mutedText,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PanelControls extends StatelessWidget {
  const _PanelControls({required this.controls, required this.iconColor});

  final LibrarySyncPanelControls controls;
  final Color iconColor;

  Widget _pauseButton() {
    const size = _LibrarySyncPanelState._visualSize;
    final status = controls.serverStatus;
    Widget buildIcon(bool paused) {
      return _ControlButton(
        tooltip: paused
            ? 'Resume automatic library scans on the server'
            : 'Pause automatic library scans on the server',
        icon: Icon(
          paused ? Icons.play_circle_outline : Icons.pause_circle_outline,
          color: iconColor,
          size: size,
        ),
        onPressed: controls.loading ? null : controls.onTogglePause,
      );
    }

    if (status != null) {
      return ListenableBuilder(
        listenable: status,
        builder: (context, _) => buildIcon(status.serverBackgroundPaused),
      );
    }
    return buildIcon(controls.effectiveServerPaused);
  }

  @override
  Widget build(BuildContext context) {
    const size = _LibrarySyncPanelState._visualSize;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _pauseButton(),
        const SizedBox(width: 4),
        _ControlButton(
          tooltip: controls.syncTooltip,
          icon: Icon(Icons.sync, color: iconColor, size: size),
          onPressed: controls.refreshDisabled ? null : controls.onSync,
          onLongPress: controls.onJellyfinSync,
        ),
        const SizedBox(width: 4),
        _ControlButton(
          tooltip: controls.refreshTooltip,
          icon: Icon(Icons.refresh, color: iconColor, size: size),
          onPressed: controls.refreshDisabled ? null : controls.onRefresh,
        ),
      ],
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.tooltip,
    required this.icon,
    this.onPressed,
    this.onLongPress,
  });

  final String tooltip;
  final Widget icon;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        onLongPress: onLongPress,
        child: SizedBox(
          width: _LibrarySyncPanelState._visualSize,
          height: _LibrarySyncPanelState._visualSize,
          child: Center(child: icon),
        ),
      ),
    );
  }
}
