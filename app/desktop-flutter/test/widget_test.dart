import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:homecinema_desktop/theme/app_theme.dart';

void main() {
  testWidgets('Theme applies without media_kit', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: homeCinemaTheme(),
        home: const Scaffold(body: Text('Smoke')),
      ),
    );
    expect(find.text('Smoke'), findsOneWidget);
  });
}
