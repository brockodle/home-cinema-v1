import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/catalog_poster_uri.dart';

void main() {
  test('catalogPosterStableWidgetKey ignores posterUrl churn', () {
    const path = 'Parks and Recreation/Season 1/S01E01.mkv';
    final a = catalogPosterStableWidgetKey({
      'root': 9,
      'path': path,
      'posterUrl': 'https://example.com/a.jpg',
    });
    final b = catalogPosterStableWidgetKey({
      'root': 9,
      'path': path,
      'posterUrl': 'https://example.com/b.jpg',
      'posterLocalKey': 'abc123.jpg',
    });
    expect(a, b);
    expect(a, 'poster|9|Parks and Recreation/Season 1/S01E01.mkv');
  });

  test('catalogPosterStableWidgetKey uses tv hub paths', () {
    final key = catalogPosterStableWidgetKey({
      '_tvHubRoot': 9,
      'title': 'Parks and Recreation',
      '_tvHubPaths': [
        'Parks and Recreation/Season 1/S01E01.mkv',
        'Parks and Recreation/Season 2/S01E01.mkv',
      ],
    });
    expect(key, 'poster|9|Parks and Recreation/Season 1/S01E01.mkv');
  });
}
