import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../ui/loading/progressive_fade.dart';

/// Staggered tile reveal for browse grids — one **row** at a time (TV episode pattern).
class LibraryGridCascadeController extends ChangeNotifier {
  Timer? _timer;

  /// `null` = cascade finished (all tiles visible); otherwise tiles `0..n-1` show.
  int? visibleCount;

  static const _maxRowSteps = 10;

  void restart(int itemCount, {int columnCount = 6}) {
    _timer?.cancel();
    if (itemCount <= 0) {
      visibleCount = null;
      notifyListeners();
      return;
    }
    final cols = columnCount.clamp(1, 24);
    final totalRows = (itemCount + cols - 1) ~/ cols;
    final rowSteps = totalRows.clamp(1, _maxRowSteps);
    visibleCount = 0;
    notifyListeners();

    final stagger = progressiveCascadeStaggerForCount(rowSteps);
    var revealedRows = 0;

    void advance() {
      revealedRows++;
      if (revealedRows >= rowSteps) {
        visibleCount = null;
        notifyListeners();
        return;
      }
      visibleCount = (revealedRows * cols).clamp(0, itemCount);
      notifyListeners();
      _timer = Timer(stagger, advance);
    }

    _timer = Timer(stagger, advance);
  }

  void cancel() {
    _timer?.cancel();
    visibleCount = null;
  }

  @override
  void dispose() {
    cancel();
    super.dispose();
  }
}
