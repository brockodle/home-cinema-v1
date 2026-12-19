import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/bootstrap/app_warmup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AppWarmup reports monotonic progress', () async {
    final fractions = <double>[];
    await AppWarmup.run(onProgress: (p) => fractions.add(p.fraction));
    expect(fractions, isNotEmpty);
    expect(fractions.last, 1.0);
    for (var i = 1; i < fractions.length; i++) {
      expect(fractions[i], greaterThanOrEqualTo(fractions[i - 1]));
    }
  });
}
