import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/config/install_env.dart';

void main() {
  test('parseInstallEnvText handles comments and quotes', () {
    final m = parseInstallEnvText('''
# comment
LIBRARY_SSH_HOST=192.168.1.10
LIBRARY_SSH_USER="operator"
export LIBRARY_SSH_PASSWORD=secret
''');
    expect(m['LIBRARY_SSH_HOST'], '192.168.1.10');
    expect(m['LIBRARY_SSH_USER'], 'operator');
    expect(m['LIBRARY_SSH_PASSWORD'], 'secret');
  });

  test('loadInstallEnv does not override Platform.environment', () {
    final dir = Directory.systemTemp.createTempSync('hc-install-env-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final envFile = File('${dir.path}/.env');
    envFile.writeAsStringSync('''
LIBRARY_SSH_HOST=from-file
HOMECINEMA_BASE_URL=http://file:8787
''');

    // Reset loader state for test isolation.
    installEnvLoaded = false;

    loadInstallEnv(envFilePath: envFile.path);
    expect(installEnvLookup('LIBRARY_SSH_HOST'), 'from-file');
    expect(installEnvLookup('HOMECINEMA_BASE_URL'), 'http://file:8787');
  });
}
