import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/api/homecinema_client.dart';
import 'package:homecinema_desktop/catalog/playback_progress_repository.dart';

void main() {
  test('runJellyfinImport coalesces concurrent callers', () async {
    final client = _FakeProgressClient();
    final repo = PlaybackProgressRepository(client);

    final a = repo.runJellyfinImport();
    final b = repo.runJellyfinImport();
    expect(repo.jellyfinSyncInFlight, isTrue);

    final results = await Future.wait([a, b]);
    expect(results.length, 2);
    expect(client.importCalls, 1);
    expect(repo.jellyfinSyncInFlight, isFalse);
  });
}

class _FakeProgressClient extends HomeCinemaClient {
  _FakeProgressClient() : super(base: 'http://127.0.0.1:8787');

  int importCalls = 0;

  @override
  Future<Map<String, dynamic>> libraryPlaybackProgressJellyfinImport({
    bool replace = false,
  }) async {
    importCalls++;
    await Future<void>.delayed(const Duration(milliseconds: 40));
    return {'imported': 1};
  }

  @override
  Future<List<Map<String, dynamic>>> libraryPlaybackProgressList() async =>
      <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> health() async => <String, dynamic>{};
}
