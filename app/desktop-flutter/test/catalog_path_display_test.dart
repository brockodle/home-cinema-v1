import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/catalog_path_display.dart';
import 'package:homecinema_desktop/library/library_root.dart';

void main() {
  test('formatCatalogPhysicalPathFromRoots joins remote base and relative path', () {
    const roots = [
      LibraryRootEntry(
        id: 4,
        label: 'movietime2 Movies',
        url: 'ssh://nas.example/mnt/media/movies2/Movies',
        remoteBasePath: '/mnt/media/movies2/Movies',
        backend: 'ssh',
      ),
    ];
    expect(
      formatCatalogPhysicalPathFromRoots(roots, 4, 'Star Trek (2009).mkv'),
      '/mnt/media/movies2/Movies/Star Trek (2009).mkv',
    );
  });
}
