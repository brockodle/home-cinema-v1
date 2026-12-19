import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/widgets/alphabet_index_bar.dart';

void main() {
  testWidgets('AlphabetIndexBar renders All chip when selectedLetter is null',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlphabetIndexBar(
            selectedLetter: null,
            onSelected: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('All'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);
    expect(find.text('#'), findsOneWidget);
  });

  testWidgets('AlphabetIndexBar shows with empty selection under # filter',
      (tester) async {
    String? selected = '#';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return Column(
                children: [
                  AlphabetIndexBar(
                    selectedLetter: selected,
                    onSelected: (v) => setState(() => selected = v),
                  ),
                  const Expanded(
                    child: Center(child: Text('No titles under “#”')),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );

    expect(find.byType(AlphabetIndexBar), findsOneWidget);
    expect(find.text('#'), findsWidgets);
    expect(find.text('No titles under “#”'), findsOneWidget);
  });
}
