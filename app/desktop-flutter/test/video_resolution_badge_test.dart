import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/video_resolution_badge.dart';

void main() {
  test('resolutionLabelFromHeight maps common tiers', () {
    expect(resolutionLabelFromHeight(480), '480p');
    expect(resolutionLabelFromHeight(576), '480p');
    expect(resolutionLabelFromHeight(720), '720p');
    expect(resolutionLabelFromHeight(1080), '1080p');
  });

  testWidgets('VideoResolutionBadge renders 1080p', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: VideoResolutionBadge(label: '1080p'),
        ),
      ),
    );
    expect(find.text('1080p'), findsOneWidget);
  });
}
