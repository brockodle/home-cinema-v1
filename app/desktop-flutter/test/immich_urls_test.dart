import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/api/immich_urls.dart';
import 'package:homecinema_desktop/config/immich_config.dart';

void main() {
  group('ImmichUrls', () {
    test('normalizeBase strips trailing slashes', () {
      expect(ImmichUrls.normalizeBase('http://host/api/'), 'http://host/api');
      expect(ImmichUrls.normalizeBase('http://host/api///'), 'http://host/api');
    });

    test('thumbnail builds preview URL', () {
      expect(
        ImmichUrls.thumbnail('http://192.168.1.1:8787/api', 'abc-123'),
        'http://192.168.1.1:8787/api/assets/abc-123/thumbnail?size=preview',
      );
    });

    test('thumbnail encodes asset id and size', () {
      expect(
        ImmichUrls.thumbnail(
          'https://homecinema.example.com/api/',
          'id/with/slash',
          size: 'thumbnail',
        ),
        'https://homecinema.example.com/api/assets/id%2Fwith%2Fslash/thumbnail?size=thumbnail',
      );
    });

    test('original builds asset URL', () {
      expect(
        ImmichUrls.original('http://host/api', 'asset-id'),
        'http://host/api/assets/asset-id/original',
      );
    });
  });

  group('deriveImmichBaseFromHomeCinema', () {
    test('public HTTPS origin', () {
      expect(
        deriveImmichBaseFromHomeCinema('https://cinema.example.com'),
        'https://cinema.example.com/api',
      );
    });

    test('LAN port 8787', () {
      expect(
        deriveImmichBaseFromHomeCinema('http://nas.example:8787'),
        'http://nas.example:8787/api',
      );
    });

    test('strips path from Home Cinema base', () {
      expect(
        deriveImmichBaseFromHomeCinema('http://nas.example:8787/api/library'),
        'http://nas.example:8787/api',
      );
    });
  });

  group('resolveImmichBaseUrl', () {
    test('settings override wins', () {
      expect(
        resolveImmichBaseUrl(
          settingsOverride: 'http://nas.example:2283',
          homeCinemaBase: 'http://nas.example:8787',
        ),
        'http://nas.example:2283/api',
      );
    });

    test('derives from Home Cinema when no override', () {
      expect(
        resolveImmichBaseUrl(homeCinemaBase: 'http://nas.example:8787'),
        'http://nas.example:8787/api',
      );
    });
  });
}
