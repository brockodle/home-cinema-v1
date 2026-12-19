import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/games/steam_vdf_parser.dart';

void main() {
  const libraryFoldersFixture = '''
"libraryfolders"
{
\t"0"
\t{
\t\t"path"\t\t"/home/user/.local/share/Steam"
\t}
}
''';

  const appManifestFixture = '''
"AppState"
{
\t"appid"\t\t"730"
\t"name"\t\t"Counter-Strike 2"
\t"installdir"\t\t"Counter-Strike Global Offensive"
}
''';

  test('parseVdf reads library folder path', () {
    final parsed = parseVdf(libraryFoldersFixture);
    final root = vdfRootInner(parsed);
    final folder = root['0'] as VdfObject;
    expect(vdfChildString(folder, 'path'),
        '/home/user/.local/share/Steam');
  });

  test('parseVdf reads appmanifest fields', () {
    final parsed = parseVdf(appManifestFixture);
    final state = vdfRootInner(parsed);
    expect(vdfChildString(state, 'appid'), '730');
    expect(vdfChildString(state, 'name'), 'Counter-Strike 2');
    expect(vdfChildString(state, 'installdir'),
        'Counter-Strike Global Offensive');
  });
}
