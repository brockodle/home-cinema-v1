import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/interaction_pause_controller.dart';

void main() {
  test('InteractionPauseController pause/resume depth', () {
    final ctl = InteractionPauseController.instance;
    ctl.resume();
    expect(ctl.isPaused, isFalse);
    ctl.pause(InteractionKind.drawer);
    expect(ctl.isPaused, isTrue);
    ctl.pause(InteractionKind.tab);
    expect(ctl.isPaused, isTrue);
    ctl.resume();
    expect(ctl.isPaused, isTrue);
    ctl.resume();
    expect(ctl.isPaused, isFalse);
  });
}
