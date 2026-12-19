import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_navigator.dart';
import 'playback_route_tracker.dart';

/// Publishes theater chrome for a root [OverlayEntry] (same host pattern as
/// [LibrarySyncPanelOverlayHost]). On VAAPI, FlView sits under the sink — chrome
/// paints in the physical top/bottom gutters the sink leaves clear.
class PlayerChromeOverlayBridge extends ChangeNotifier {
  PlayerChromeOverlayBridge._();

  static final PlayerChromeOverlayBridge instance =
      PlayerChromeOverlayBridge._();

  WidgetBuilder? _builder;
  bool _active = false;

  WidgetBuilder? get builder => _builder;
  bool get active => _active;

  bool _notifyScheduled = false;

  void publish({required bool active, WidgetBuilder? builder}) {
    _active = active;
    _builder = active ? builder : null;
    _scheduleNotify();
  }

  void clear() {
    if (!_active && _builder == null) return;
    _active = false;
    _builder = null;
    _scheduleNotify();
  }

  /// Never notify during build — that freezes the Flutter UI while VAAPI keeps playing.
  void _scheduleNotify() {
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _notifyScheduled = false;
      notifyListeners();
    });
  }
}

/// Root-overlay host: floating player chrome above the route (FlView), in the
/// region the VAAPI sink leaves clear via physical gutters.
class PlayerChromeOverlayHost extends StatefulWidget {
  const PlayerChromeOverlayHost({super.key});

  @override
  State<PlayerChromeOverlayHost> createState() =>
      _PlayerChromeOverlayHostState();
}

class _PlayerChromeOverlayHostState extends State<PlayerChromeOverlayHost> {
  OverlayEntry? _entry;

  @override
  void initState() {
    super.initState();
    PlayerChromeOverlayBridge.instance.addListener(_onChanged);
    playbackRouteTracker.playerRouteOnTop.addListener(_onChanged);
    playbackRouteTracker.playerLeaving.addListener(_onChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureMounted());
  }

  void _onChanged() {
    // Never markNeedsBuild synchronously — publish/leave can fire while a
    // ListenableBuilder ancestor is building (setState-during-build freeze).
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _entry?.markNeedsBuild();
      });
      return;
    }
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _entry?.markNeedsBuild();
      });
    });
  }

  void _ensureMounted() {
    if (!mounted) return;
    final overlay = homeCinemaRootNavigatorKey.currentState?.overlay;
    if (overlay == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureMounted());
      return;
    }
    if (_entry != null) return;
    _entry = OverlayEntry(
      builder: (context) => const _PlayerChromeOverlayLayer(),
    );
    overlay.insert(_entry!);
  }

  @override
  void dispose() {
    PlayerChromeOverlayBridge.instance.removeListener(_onChanged);
    playbackRouteTracker.playerRouteOnTop.removeListener(_onChanged);
    playbackRouteTracker.playerLeaving.removeListener(_onChanged);
    _entry?.remove();
    _entry = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _PlayerChromeOverlayLayer extends StatelessWidget {
  const _PlayerChromeOverlayLayer();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        PlayerChromeOverlayBridge.instance,
        playbackRouteTracker.playerRouteOnTop,
        playbackRouteTracker.playerLeaving,
      ]),
      builder: (context, _) {
        final bridge = PlayerChromeOverlayBridge.instance;
        final onPlayer = playbackRouteTracker.playerRouteOnTop.value &&
            !playbackRouteTracker.playerLeaving.value;
        final builder = bridge.builder;
        if (!onPlayer || !bridge.active || builder == null) {
          return const SizedBox.shrink();
        }
        // Above the player route; VAAPI gutters keep these lanes uncovered.
        return Positioned.fill(
          child: IgnorePointer(
            ignoring: false,
            child: Material(
              type: MaterialType.transparency,
              // PreferBelow tooltips must paint past chrome lane bounds.
              clipBehavior: Clip.none,
              child: builder(context),
            ),
          ),
        );
      },
    );
  }
}
