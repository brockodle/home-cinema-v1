import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/system/idle_inhibit.dart';

void main() {
  tearDown(IdleInhibit.instance.resetForTest);

  test('shouldInhibit is false without holders', () {
    expect(IdleInhibit.instance.shouldInhibitForTest, isFalse);
  });

  test('acquire/release reference-counts by tag', () {
    IdleInhibit.instance.acquire('video');
    expect(IdleInhibit.instance.shouldInhibitForTest, isTrue);

    IdleInhibit.instance.acquire('music');
    IdleInhibit.instance.release('video');
    expect(IdleInhibit.instance.shouldInhibitForTest, isTrue);

    IdleInhibit.instance.release('music');
    expect(IdleInhibit.instance.shouldInhibitForTest, isFalse);
  });

  test('explicit backgrounding suppresses inhibit until foreground returns', () {
    IdleInhibit.instance.acquire('video');
    IdleInhibit.instance.setAppInForeground(false);
    expect(IdleInhibit.instance.shouldInhibitForTest, isFalse);

    IdleInhibit.instance.setAppInForeground(true);
    expect(IdleInhibit.instance.shouldInhibitForTest, isTrue);
  });

  test('inactive/paused lifecycle keeps inhibit; hidden drops it', () {
    IdleInhibit.instance.acquire('video');

    IdleInhibit.instance.setFromAppLifecycle(AppLifecycleState.inactive);
    expect(IdleInhibit.instance.shouldInhibitForTest, isTrue);

    IdleInhibit.instance.setFromAppLifecycle(AppLifecycleState.paused);
    expect(IdleInhibit.instance.shouldInhibitForTest, isTrue);

    IdleInhibit.instance.setFromAppLifecycle(AppLifecycleState.hidden);
    expect(IdleInhibit.instance.shouldInhibitForTest, isFalse);

    IdleInhibit.instance.setFromAppLifecycle(AppLifecycleState.resumed);
    expect(IdleInhibit.instance.shouldInhibitForTest, isTrue);
  });
}
