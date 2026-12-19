import 'package:flutter/foundation.dart';

import 'library_catalog_controller.dart';

/// Narrow UI state for library shell loading chrome (avoids full-screen setState).
class LibraryCatalogSyncController extends ChangeNotifier {
  LibraryCatalogSyncController({LibraryCatalogController? catalog})
      : catalog = catalog ?? LibraryCatalogController();

  final LibraryCatalogController catalog;

  bool loading = true;
  Object? error;
  String? libraryStatusNote;
  List<String> scanWarnings = const [];

  List<Map<String, dynamic>> get items => catalog.items;
  int? get catalogRevision => catalog.localCatalogRevision;

  void setLoading(bool value) {
    if (loading == value) return;
    loading = value;
    notifyListeners();
  }

  void setError(Object? value) {
    if (error == value) return;
    error = value;
    notifyListeners();
  }

  void setStatusNote(String? note) {
    if (libraryStatusNote == note) return;
    libraryStatusNote = note;
    notifyListeners();
  }

  void applyCatalogPayload({
    required List<Map<String, dynamic>> nextItems,
    int? revision,
    String? generated,
    List<String> warnings = const [],
  }) {
    catalog.applyPayload(
      nextItems: nextItems,
      revision: revision,
      generated: generated,
    );
    scanWarnings = warnings;
    notifyListeners();
  }

  @override
  void dispose() {
    catalog.dispose();
    super.dispose();
  }
}
