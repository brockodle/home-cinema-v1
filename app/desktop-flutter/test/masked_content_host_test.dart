import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/ui/loading/home_cinema_loader.dart';
import 'package:homecinema_desktop/ui/loading/masked_content_host.dart';

void main() {
  testWidgets('MaskedContentHost shows loader until prepare completes', (
    tester,
  ) async {
    final completer = Completer<void>();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MaskedContentHost(
            prepare: () => completer.future,
            child: const Text('Content'),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(HomeCinemaLoader), findsOneWidget);
    // Content stays painted under the mask (interaction-first); taps are ignored.
    expect(find.text('Content'), findsOneWidget);

    completer.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(HomeCinemaLoader), findsNothing);
    expect(find.text('Content'), findsOneWidget);
  });
}
