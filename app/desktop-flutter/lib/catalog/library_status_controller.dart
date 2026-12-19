import 'package:flutter/foundation.dart';

/// Catalog scan / refresh status for the library sync panel (no Widget rebuilds).
class LibraryStatusController extends ChangeNotifier {
  Map<String, dynamic>? catalogStatus;
  bool serverBackgroundPaused = false;

  void applyStatus({
    required Map<String, dynamic> status,
    bool? backgroundPaused,
  }) {
    catalogStatus = status;
    if (backgroundPaused != null) serverBackgroundPaused = backgroundPaused;
    notifyListeners();
  }

  void setBackgroundPaused(bool paused) {
    if (serverBackgroundPaused == paused) return;
    serverBackgroundPaused = paused;
    notifyListeners();
  }

  void clearCatalogStatus() {
    catalogStatus = null;
    notifyListeners();
  }
}
