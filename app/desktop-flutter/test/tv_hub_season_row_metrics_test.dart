import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/screens/tv_hub_widgets.dart';

void main() {
  group('TvHubSeasonRowMetrics', () {
    test('shrinks tabs on narrow viewports', () {
      final w = TvHubSeasonRowMetrics.tabWidth(400, 8);
      expect(w, lessThan(TvHubSeasonRowMetrics.maxTabWidth));
      expect(w, greaterThanOrEqualTo(TvHubSeasonRowMetrics.minTabWidth));
    });

    test('tabsPerRow fits within viewport at min width', () {
      const viewport = 400.0;
      final perRow = TvHubSeasonRowMetrics.tabsPerRow(viewport);
      final tabW = TvHubSeasonRowMetrics.tabWidth(viewport, perRow);
      final total = perRow * tabW + (perRow - 1) * TvHubSeasonRowMetrics.tabGap;
      expect(total, lessThanOrEqualTo(viewport + 0.5));
    });

    test('wrapRowCount grows when seasons exceed one row', () {
      const viewport = 360.0;
      const count = 12;
      final perRow = TvHubSeasonRowMetrics.tabsPerRow(viewport);
      expect(
        TvHubSeasonRowMetrics.wrapRowCount(viewport, count),
        greaterThan(1),
      );
      expect(perRow, lessThan(count));
    });

    test('row height tracks tab width', () {
      final h = TvHubSeasonRowMetrics.rowHeight(100);
      expect(h, closeTo(100 * 1.5 + TvHubSeasonRowMetrics.labelBlockHeight, 0.01));
    });
  });
}
