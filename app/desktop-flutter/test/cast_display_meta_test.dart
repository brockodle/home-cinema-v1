import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/cast_display.dart';

void main() {
  test('stringMetaList and imdbIdFromMeta', () {
    final m = <String, dynamic>{
      'directors': ['Jim Henson', '', 'Jim Henson'],
      'imdbId': 'tt0091369',
    };
    expect(stringMetaList(m, 'directors'), ['Jim Henson', 'Jim Henson']);
    expect(imdbIdFromMeta(m), 'tt0091369');
    expect(imdbIdFromMeta({'imdbId': 'nope'}), isNull);
  });

  test('endsAtLabel uses runtime minutes', () {
    final label = endsAtLabel(
      m: {'runtime': 101},
      now: DateTime(2026, 7, 18, 15, 34),
    );
    expect(label, 'Ends at 5:15 PM');
  });
}
