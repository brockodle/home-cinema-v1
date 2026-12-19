import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/api/homecinema_client.dart';
import 'package:homecinema_desktop/catalog/tv_show_metadata.dart';

void main() {
  test('verifyAndPickTvHeroDisplayUri accepts cached same-origin hero bytes', () async {
    final client = _FakeHeroBytesClient(
      bytesByUrl: {
        'http://127.0.0.1:8787/api/library/poster/'
            'b3306b9e8f43dc5dd4f09943114fcacea23ee78c5fb71aab54f95213a0d90a36.jpg':
            List.filled(64, 1),
      },
    );
    final uri = await verifyAndPickTvHeroDisplayUri(
      client,
      backdropUrl:
          'https://artworks.thetvdb.com/banners/fanart/original/71470-28.jpg',
      backdropLocalKey:
          'b3306b9e8f43dc5dd4f09943114fcacea23ee78c5fb71aab54f95213a0d90a36.jpg',
    );
    expect(
      uri,
      'http://127.0.0.1:8787/api/library/poster/'
      'b3306b9e8f43dc5dd4f09943114fcacea23ee78c5fb71aab54f95213a0d90a36.jpg',
    );
  });

  test('verifyAndPickTvHeroDisplayUri probes remote TVDB fanart when uncached', () async {
    final client = _FakeHeroBytesClient(
      bytesByUrl: {
        'https://artworks.thetvdb.com/banners/fanart/original/71470-28.jpg':
            List.filled(128, 2),
      },
    );
    final uri = await verifyAndPickTvHeroDisplayUri(
      client,
      backdropUrl:
          'https://artworks.thetvdb.com/banners/fanart/original/71470-28.jpg',
    );
    expect(uri, contains('/fanart/original/71470-28.jpg'));
  });

  test('verifyAndPickTvHeroDisplayUri rejects when bytes missing', () async {
    final client = _FakeHeroBytesClient(bytesByUrl: {});
    final uri = await verifyAndPickTvHeroDisplayUri(
      client,
      backdropUrl:
          'https://artworks.thetvdb.com/banners/fanart/original/71470-28.jpg',
    );
    expect(uri, isNull);
  });
}

class _FakeHeroBytesClient extends HomeCinemaClient {
  _FakeHeroBytesClient({required this.bytesByUrl}) : super(base: 'http://127.0.0.1:8787');

  final Map<String, List<int>> bytesByUrl;

  @override
  Future<List<int>?> readHttpBytes(
    Uri uri, {
    Duration timeout = const Duration(seconds: 28),
  }) async {
    return bytesByUrl[uri.toString()];
  }
}
