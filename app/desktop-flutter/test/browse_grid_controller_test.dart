import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/input/browse_grid_controller.dart';
import 'package:homecinema_desktop/input/home_cinema_intents.dart';

void main() {
  test('move right wraps to next row', () {
    final c = BrowseGridController(itemCount: 5, columnCount: 2);
    expect(c.focusedIndex, 0);
    expect(c.move(GridMoveDirection.right), isTrue);
    expect(c.focusedIndex, 1);
    expect(c.move(GridMoveDirection.right), isTrue);
    expect(c.focusedIndex, 2);
  });

  test('move left from row start goes to previous row end', () {
    final c = BrowseGridController(itemCount: 5, columnCount: 2);
    c.updateLayout(itemCount: 5, columnCount: 2);
    while (c.focusedIndex < 2) {
      c.move(GridMoveDirection.right);
    }
    expect(c.focusedIndex, 2);
    expect(c.move(GridMoveDirection.left), isTrue);
    expect(c.focusedIndex, 1);
  });

  test('move down clamps when row is short', () {
    final c = BrowseGridController(itemCount: 3, columnCount: 2);
    c.move(GridMoveDirection.right);
    c.move(GridMoveDirection.right);
    expect(c.focusedIndex, 2);
    expect(c.move(GridMoveDirection.down), isFalse);
  });

  test('updateLayout clamps focused index', () {
    final c = BrowseGridController(itemCount: 10, columnCount: 3);
    for (var i = 0; i < 5; i++) {
      c.move(GridMoveDirection.right);
    }
    c.updateLayout(itemCount: 3, columnCount: 3);
    expect(c.focusedIndex, 2);
  });
}
