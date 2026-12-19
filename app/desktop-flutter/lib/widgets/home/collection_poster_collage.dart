import 'package:flutter/material.dart';

import '../../api/homecinema_client.dart';
import '../../api/immich_api_client.dart';
import '../../catalog/catalog_poster_uri.dart';
import '../music_artist_portrait_tile.dart';
import '../catalog_poster_image.dart';
import '../photos/immich_remote_image.dart';

/// 2×2 poster collage for collection tile backgrounds.
class CollectionPosterCollage extends StatelessWidget {
  const CollectionPosterCollage({
    super.key,
    required this.client,
    required this.items,
    required this.accent,
    this.immichClient,
  });

  final HomeCinemaClient client;
  final List<Map<String, dynamic>> items;
  final Color accent;
  final ImmichApiClient? immichClient;

  @override
  Widget build(BuildContext context) {
    final cells = List<Map<String, dynamic>?>.generate(
      4,
      (i) => i < items.length ? items[i] : null,
    );

    Widget cell(Map<String, dynamic>? item) {
      if (item == null) return _placeholder(accent);
      final immichId = '${item['immichAssetId'] ?? ''}'.trim();
      if (immichId.isNotEmpty &&
          immichClient != null &&
          immichClient!.isConfigured) {
        return ImmichRemoteImage(
          client: immichClient!,
          assetId: immichId,
          fit: BoxFit.cover,
          placeholder: _placeholder(accent),
          error: _placeholder(accent),
        );
      }
      if (item['_collageMusicArtist'] == true) {
        final rawTracks = item['_collageTracks'];
        if (rawTracks is List) {
          final tracks = <Map<String, dynamic>>[];
          for (final t in rawTracks) {
            if (t is Map<String, dynamic>) {
              tracks.add(t);
            } else if (t is Map) {
              tracks.add(Map<String, dynamic>.from(t));
            }
          }
          if (tracks.isNotEmpty) {
            return MusicArtistPortraitTile(
              client: client,
              tracks: tracks,
              placeholder: _placeholder(accent),
            );
          }
        }
      }
      if (resolveCatalogPosterUri(client, item) != null) {
        return CatalogPosterImage(
          client: client,
          item: item,
          fit: BoxFit.cover,
          placeholder: _placeholder(accent),
          errorPlaceholder: _placeholder(accent),
        );
      }
      return _placeholder(accent);
    }

    return Column(
      children: [
        Expanded(
          child: Row(
            children: [
              Expanded(child: cell(cells[0])),
              const SizedBox(width: 2),
              Expanded(child: cell(cells[1])),
            ],
          ),
        ),
        const SizedBox(height: 2),
        Expanded(
          child: Row(
            children: [
              Expanded(child: cell(cells[2])),
              const SizedBox(width: 2),
              Expanded(child: cell(cells[3])),
            ],
          ),
        ),
      ],
    );
  }

  Widget _placeholder(Color accent) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accent.withValues(alpha: 0.35),
            const Color(0xFF0A0C10),
          ],
        ),
      ),
    );
  }
}
