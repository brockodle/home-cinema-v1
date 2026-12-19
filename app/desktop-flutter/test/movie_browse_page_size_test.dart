import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/movie_browse_page_size.dart';

void main() {
  test('MovieBrowsePageSize round-trips stored api limits', () {
    expect(MovieBrowsePageSize.fromStoredValue(25), MovieBrowsePageSize.n25);
    expect(MovieBrowsePageSize.fromStoredValue(50), MovieBrowsePageSize.n50);
    expect(MovieBrowsePageSize.fromStoredValue(75), MovieBrowsePageSize.n75);
    expect(MovieBrowsePageSize.fromStoredValue(0), MovieBrowsePageSize.all);
    expect(MovieBrowsePageSize.fromStoredValue(48), isNull);
  });
}
