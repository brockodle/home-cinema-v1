import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/music_errored_tracks_store.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform {
  @override
  Future<String?> getApplicationSupportPath() async => '/tmp';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  PathProviderPlatform.instance = _FakePathProvider();

  test('musicErroredTrackKey normalizes path', () {
    expect(
      musicErroredTrackKey(11, 'Artist/Album/track.mp3'),
      '11|Artist/Album/track.mp3',
    );
  });

  test('mark and clear errored track', () async {
    final store = MusicErroredTracksStore(
      apiBase: 'http://test-errored-${DateTime.now().microsecondsSinceEpoch}',
    );
    await store.ensureLoaded();
    expect(store.isErrored(10, 'a/b.mp3'), isFalse);
    await store.markErrored(10, 'a/b.mp3', reason: 'HTTP 502');
    expect(store.isErrored(10, 'a/b.mp3'), isTrue);
    expect(store.reasonFor(10, 'a/b.mp3'), 'HTTP 502');
    await store.clear(10, 'a/b.mp3');
    expect(store.isErrored(10, 'a/b.mp3'), isFalse);
  });
}
