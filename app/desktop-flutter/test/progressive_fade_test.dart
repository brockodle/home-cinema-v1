import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/ui/loading/progressive_fade.dart';

void main() {
  group('progressiveCascadeStaggerForCount', () {
    test('caps stagger at 40ms and floors at 1ms', () {
      expect(
        progressiveCascadeStaggerForCount(1).inMilliseconds,
        kProgressiveCascadeStagger.inMilliseconds,
      );
      expect(
        progressiveCascadeStaggerForCount(100).inMilliseconds,
        8,
      );
      expect(
        progressiveCascadeStaggerForCount(20).inMilliseconds,
        40,
      );
    });
  });

  group('progressiveCascadeOpacity', () {
    test('reveals tiles up to visibleCount', () {
      expect(
        progressiveCascadeOpacity(index: 0, visibleCount: 3),
        1.0,
      );
      expect(
        progressiveCascadeOpacity(index: 3, visibleCount: 3),
        0.0,
      );
    });
  });
}
