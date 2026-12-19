import 'package:flutter/foundation.dart';

/// Catalog items and revision for the library screen (no Widget).
class LibraryCatalogController extends ChangeNotifier {
  List<Map<String, dynamic>> items = const [];
  int? localCatalogRevision;
  String? generatedAt;

  void applyPayload({
    required List<Map<String, dynamic>> nextItems,
    int? revision,
    String? generated,
  }) {
    items = nextItems;
    if (revision != null) localCatalogRevision = revision;
    if (generated != null) generatedAt = generated;
    notifyListeners();
  }

  void replaceItems(List<Map<String, dynamic>> next) {
    items = next;
    notifyListeners();
  }
}
