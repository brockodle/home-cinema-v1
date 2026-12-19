import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/metadata_apply_coordinator.dart';

void main() {
  test('MetadataApplyCoordinator runs three jobs strictly in order', () async {
    final coord = MetadataApplyCoordinator.instance;
    final order = <String>[];
    var active = 0;
    var maxActive = 0;

    Future<String> job(String id, int ms) {
      return coord.enqueue(() async {
        active++;
        maxActive = active > maxActive ? active : maxActive;
        order.add('start:$id');
        await Future<void>.delayed(Duration(milliseconds: ms));
        order.add('end:$id');
        active--;
        return id;
      });
    }

    final results = await Future.wait([
      job('a', 30),
      job('b', 10),
      job('c', 10),
    ]);

    expect(results, ['a', 'b', 'c']);
    expect(maxActive, 1);
    expect(order, [
      'start:a',
      'end:a',
      'start:b',
      'end:b',
      'start:c',
      'end:c',
    ]);
    expect(coord.queuedCount, 0);
  });
}
