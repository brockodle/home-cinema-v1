import 'dart:async';

import 'package:flutter/material.dart';

import '../api/immich_api_client.dart';
import '../app_navigator.dart';
import '../navigation/library_route.dart';
import '../photos/photos_library_service.dart';
import '../photos/photos_models.dart';
import '../theme/app_spacing.dart';
import '../theme/section_accent.dart';
import '../widgets/photos/immich_remote_image.dart';
import '../widgets/photos/photo_timeline_grid.dart';
import 'photo_asset_screen.dart';

void openPhotosAlbumScreen(
  BuildContext context, {
  required ImmichApiClient client,
  required PhotosLibraryService photos,
  required ImmichAlbum album,
}) {
  final nav = homeCinemaRootNavigatorKey.currentState ?? Navigator.of(context);
  nav.push(
    homeCinemaLibraryFadeRoute(
      builder: (_) => PhotosAlbumScreen(
        client: client,
        photos: photos,
        album: album,
      ),
      settings: RouteSettings(name: '/photos/album/${album.id}'),
    ),
  );
}

class PhotosAlbumScreen extends StatefulWidget {
  const PhotosAlbumScreen({
    super.key,
    required this.client,
    required this.photos,
    required this.album,
  });

  final ImmichApiClient client;
  final PhotosLibraryService photos;
  final ImmichAlbum album;

  @override
  State<PhotosAlbumScreen> createState() => _PhotosAlbumScreenState();
}

class _PhotosAlbumScreenState extends State<PhotosAlbumScreen> {
  ImmichAlbum? _album;
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final a = await widget.photos.loadAlbumDetail(widget.album.id);
      if (!mounted) return;
      setState(() {
        _album = a;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
        _album = widget.album;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final album = _album ?? widget.album;
    return Theme(
      data: themeForLibrarySection(Theme.of(context), LibrarySection.photos),
      child: Scaffold(
        appBar: AppBar(
          title: Text(album.albumName),
        ),
        body: _loading && album.assets.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : _error != null && album.assets.isEmpty
                ? Center(child: Text('$_error'))
                : PhotoTimelineGrid(
                    client: widget.client,
                    assets: album.assets,
                    onAssetTap: (ctx, asset, index) => openPhotoAssetViewer(
                      ctx,
                      client: widget.client,
                      photos: widget.photos,
                      assets: album.assets,
                      initialIndex: index,
                    ),
                    empty: const Center(child: Text('No photos in this album')),
                  ),
      ),
    );
  }
}

class PhotosAlbumList extends StatelessWidget {
  const PhotosAlbumList({
    super.key,
    required this.client,
    required this.albums,
    required this.onAlbumTap,
  });

  final ImmichApiClient client;
  final List<ImmichAlbum> albums;
  final void Function(ImmichAlbum album) onAlbumTap;

  @override
  Widget build(BuildContext context) {
    if (albums.isEmpty) {
      return const Center(
        child: Text('No albums shared with you yet'),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(AppSpacing.pageH),
      itemCount: albums.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final album = albums[i];
        final thumbId = album.thumbnailAssetId ??
            (album.assets.isNotEmpty ? album.assets.first.id : null);
        return ListTile(
          leading: thumbId != null
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: 56,
                    height: 56,
                    child: ImmichRemoteImage(
                      client: client,
                      assetId: thumbId,
                      fit: BoxFit.cover,
                      error: PhotoTimelineGrid.photoPlaceholder(),
                    ),
                  ),
                )
              : const Icon(Icons.photo_album_outlined),
          title: Text(album.albumName),
          subtitle: Text(
            '${album.assetCount} photo${album.assetCount == 1 ? '' : 's'}',
          ),
          onTap: () => onAlbumTap(album),
        );
      },
    );
  }
}
