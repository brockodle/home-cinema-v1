import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/translate_scope_menu.dart';

void main() {
  testWidgets('TranslateScopeMenu shows all TV scope options', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslateScopeMenu(
            enabled: true,
            availableScopes: {
              MetadataTranslateScope.episode,
              MetadataTranslateScope.season,
              MetadataTranslateScope.show,
            },
            onScopeSelected: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('Translate to English'), findsOneWidget);
    await tester.tap(find.text('Translate to English'));
    await tester.pumpAndSettle();
    expect(find.text('This episode'), findsOneWidget);
    expect(find.text('This season'), findsOneWidget);
    expect(find.text('Whole show (+ all episodes)'), findsOneWidget);
  });

  test('defaultTranslateScopesFromCapabilities returns empty when unavailable', () {
    expect(defaultTranslateScopesFromCapabilities(null), isEmpty);
    expect(
      defaultTranslateScopesFromCapabilities({'ok': false}),
      isEmpty,
    );
    expect(
      defaultTranslateScopesFromCapabilities({
        'ok': true,
        'scopes': ['episode', 'season', 'show'],
      }),
      {
        MetadataTranslateScope.episode,
        MetadataTranslateScope.season,
        MetadataTranslateScope.show,
      },
    );
  });
}
