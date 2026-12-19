import 'package:flutter/material.dart';

/// Root [Navigator] for the whole app — used to pop the SMB player from nested
/// callbacks after [Navigator.pop] invalidates the player [BuildContext].
final GlobalKey<NavigatorState> homeCinemaRootNavigatorKey =
    GlobalKey<NavigatorState>();
