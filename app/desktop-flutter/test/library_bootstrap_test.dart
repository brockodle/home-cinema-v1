import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/bootstrap/library_bootstrap.dart';
import 'package:homecinema_desktop/catalog/artwork_catalog.dart';

void main() {
  test('LibraryBootstrapProgress carries artwork counts', () {
    const p = LibraryBootstrapProgress(
      fraction: 0.5,
      label: 'Caching artwork… (3 / 10)',
      artworkDone: 3,
      artworkFailed: 0,
      artworkTotal: 10,
    );
    expect(p.artworkDone, 3);
    expect(p.artworkTotal, 10);
    expect(p.fraction, 0.5);
  });

  test('ArtworkWarmupException carries partial result', () {
    const partial = LibraryBootstrapResult(
      catalogItems: [],
      movieBrowseRows: [],
      tvBrowseRows: [],
      serverReachable: true,
      libraryRemoteEnabled: true,
      localCatalogAvailable: true,
    );
    final e = ArtworkWarmupException(
      const ArtworkWarmupStats(
        total: 10,
        skipped: 5,
        succeeded: 4,
        failed: 1,
      ),
      partialResult: partial,
    );
    expect(e.toString(), contains('1 failed'));
    expect(e.partialResult, same(partial));
  });

  test('LibraryBootstrapResult.hasUsableLibrary requires server + items', () {
    const ok = LibraryBootstrapResult(
      catalogItems: [{'title': 'A'}],
      movieBrowseRows: [],
      tvBrowseRows: [],
      serverReachable: true,
      libraryRemoteEnabled: true,
      localCatalogAvailable: true,
    );
    expect(ok.hasUsableLibrary, isTrue);

    const noServer = LibraryBootstrapResult(
      catalogItems: [{'title': 'A'}],
      movieBrowseRows: [],
      tvBrowseRows: [],
      serverReachable: false,
      libraryRemoteEnabled: false,
      localCatalogAvailable: true,
    );
    expect(noServer.hasUsableLibrary, isFalse);
  });
}
