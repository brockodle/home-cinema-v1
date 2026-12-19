import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('IndexedStack switches tabs without fade shell', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: _TabHarness(),
      ),
    );
    await tester.pump();
    expect(find.text('Tab A'), findsOneWidget);

    await tester.tap(find.text('Switch'));
    await tester.pump();

    expect(find.text('Tab B'), findsOneWidget);
    expect(find.text('Tab A'), findsNothing);
  });
}

class _TabHarness extends StatefulWidget {
  const _TabHarness();

  @override
  State<_TabHarness> createState() => _TabHarnessState();
}

class _TabHarnessState extends State<_TabHarness> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          TextButton(
            onPressed: () => setState(() => _index = 1),
            child: const Text('Switch'),
          ),
          Expanded(
            child: IndexedStack(
              index: _index,
              children: const [
                Center(child: Text('Tab A')),
                Center(child: Text('Tab B')),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
