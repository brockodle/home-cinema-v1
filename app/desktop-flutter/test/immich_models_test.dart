import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/photos/photos_models.dart';

void main() {
  group('ImmichAsset.fromJson', () {
    test('parses full asset', () {
      final asset = ImmichAsset.fromJson({
        'id': 'asset-1',
        'type': 'IMAGE',
        'originalFileName': 'vacation.jpg',
        'localDateTime': '2024-06-01T12:00:00.000Z',
        'fileCreatedAt': '2024-05-31T08:00:00.000Z',
        'thumbhash': 'abc',
        'exifInfo': {'iso': 100},
      });
      expect(asset.id, 'asset-1');
      expect(asset.type, 'IMAGE');
      expect(asset.originalFileName, 'vacation.jpg');
      expect(asset.localDateTime, DateTime.parse('2024-06-01T12:00:00.000Z'));
      expect(asset.exifInfo?['iso'], 100);
      expect(asset.displayTitle, 'vacation.jpg');
      expect(asset.sortDate, asset.localDateTime);
    });

    test('handles missing fields safely', () {
      final asset = ImmichAsset.fromJson({});
      expect(asset.id, '');
      expect(asset.type, 'IMAGE');
      expect(asset.originalFileName, isNull);
      expect(asset.displayTitle, '');
      expect(asset.sortDate, isNull);
    });
  });

  group('ImmichAlbum.fromJson', () {
    test('parses album list item', () {
      final album = ImmichAlbum.fromJson({
        'id': 'album-1',
        'albumName': 'Summer',
        'description': 'Trip photos',
        'assetCount': 12,
        'albumThumbnailAssetId': 'thumb-1',
      });
      expect(album.id, 'album-1');
      expect(album.albumName, 'Summer');
      expect(album.description, 'Trip photos');
      expect(album.assetCount, 12);
      expect(album.thumbnailAssetId, 'thumb-1');
      expect(album.assets, isEmpty);
    });

    test('parses nested assets', () {
      final album = ImmichAlbum.fromJson({
        'id': 'album-2',
        'name': 'Family',
        'assets': [
          {'id': 'a1', 'type': 'IMAGE'},
          {'id': 'a2', 'type': 'VIDEO'},
        ],
      });
      expect(album.albumName, 'Family');
      expect(album.assets.length, 2);
      expect(album.assetCount, 2);
    });
  });

  group('ImmichSearchResult.fromSearchResponse', () {
    test('parses search metadata response', () {
      final result = ImmichSearchResult.fromSearchResponse({
        'assets': {
          'items': [
            {'id': 'x1', 'originalFileName': 'one.jpg'},
            {'id': 'x2', 'originalFileName': 'two.jpg'},
          ],
          'nextPage': 2,
        },
      });
      expect(result.items.length, 2);
      expect(result.items.first.id, 'x1');
      expect(result.nextPage, 2);
    });

    test('handles missing assets block', () {
      final result = ImmichSearchResult.fromSearchResponse({});
      expect(result.items, isEmpty);
      expect(result.nextPage, isNull);
    });

    test('parses string nextPage from Immich', () {
      final result = ImmichSearchResult.fromSearchResponse({
        'assets': {
          'items': [],
          'nextPage': '2',
        },
      });
      expect(result.nextPage, 2);
    });
  });
}
