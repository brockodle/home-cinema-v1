import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'home_cinema_intents.dart';

/// Tracks focused cell in a poster/browse grid and scrolls it into view.
class BrowseGridController extends ChangeNotifier {
  BrowseGridController({this.itemCount = 0, this.columnCount = 1});

  int itemCount;
  int columnCount;
  int _focusedIndex = 0;
  final List<FocusNode> _focusNodes = [];

  int get focusedIndex =>
      itemCount > 0 ? _focusedIndex.clamp(0, itemCount - 1) : 0;

  FocusNode focusNodeFor(int index) {
    while (_focusNodes.length <= index) {
      _focusNodes.add(
        FocusNode(debugLabel: 'browse_grid_${_focusNodes.length}'),
      );
    }
    return _focusNodes[index];
  }

  void updateLayout({required int itemCount, required int columnCount}) {
    final cols = columnCount < 1 ? 1 : columnCount;
    if (this.itemCount == itemCount && this.columnCount == cols) return;
    this.itemCount = itemCount;
    this.columnCount = cols;
    if (_focusedIndex >= itemCount) {
      _focusedIndex = itemCount > 0 ? itemCount - 1 : 0;
    }
    notifyListeners();
  }

  void disposeNodes() {
    for (final n in _focusNodes) {
      n.dispose();
    }
    _focusNodes.clear();
  }

  @override
  void dispose() {
    disposeNodes();
    super.dispose();
  }

  int get row => focusedIndex ~/ columnCount;
  int get col => focusedIndex % columnCount;

  bool move(GridMoveDirection direction) {
    if (itemCount <= 0) return false;
    final r = row;
    final c = col;
    final maxRow = (itemCount - 1) ~/ columnCount;
    var nr = r;
    var nc = c;
    switch (direction) {
      case GridMoveDirection.left:
        if (c > 0) {
          nc = c - 1;
        } else if (r > 0) {
          nr = r - 1;
          nc = columnCount - 1;
        } else {
          return false;
        }
      case GridMoveDirection.right:
        if (c < columnCount - 1 && focusedIndex + 1 < itemCount) {
          nc = c + 1;
        } else if (r < maxRow) {
          nr = r + 1;
          nc = 0;
        } else {
          return false;
        }
      case GridMoveDirection.up:
        if (r > 0) {
          nr = r - 1;
          final target = nr * columnCount + c;
          if (target < itemCount) {
            nc = c;
          } else {
            nc = (itemCount - 1) % columnCount;
          }
        } else {
          return false;
        }
      case GridMoveDirection.down:
        if (r < maxRow) {
          nr = r + 1;
          final target = nr * columnCount + c;
          if (target < itemCount) {
            nc = c;
          } else {
            return false;
          }
        } else {
          return false;
        }
    }
    final next = nr * columnCount + nc;
    if (next == focusedIndex || next < 0 || next >= itemCount) return false;
    _focusedIndex = next;
    notifyListeners();
    focusNodeFor(next).requestFocus();
    return true;
  }

  void focusFirst() {
    if (itemCount <= 0) return;
    _focusedIndex = 0;
    notifyListeners();
    focusNodeFor(0).requestFocus();
  }

  void onCellFocused(int index) {
    if (index < 0 || index >= itemCount) return;
    if (_focusedIndex == index) return;
    _focusedIndex = index;
    notifyListeners();
  }

  Future<void> ensureVisible(BuildContext context, int index) async {
    final ctx = focusNodeFor(index).context;
    if (ctx == null || !ctx.mounted) return;
    await Scrollable.ensureVisible(
      ctx,
      alignment: 0.3,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
    );
  }
}
