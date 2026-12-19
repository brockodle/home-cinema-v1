import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/immich_api_client.dart';
import '../app_navigator.dart';
import '../navigation/library_route.dart';
import '../photos/photos_library_service.dart';
import '../photos/photos_models.dart';
import '../theme/section_accent.dart';
import '../ui/loading/home_cinema_loader.dart';
import '../ui/loading/progressive_fade.dart';
import '../widgets/photos/immich_remote_image.dart';

void openPhotoAssetViewer(
  BuildContext context, {
  required ImmichApiClient client,
  required PhotosLibraryService photos,
  required List<ImmichAsset> assets,
  required int initialIndex,
}) {
  final nav = homeCinemaRootNavigatorKey.currentState ?? Navigator.of(context);
  nav.push(
    homeCinemaLibraryFadeRoute(
      builder: (_) => PhotoAssetScreen(
        client: client,
        photos: photos,
        assets: assets,
        initialIndex: initialIndex,
      ),
      settings: RouteSettings(
        name: '/photos/asset/${assets[initialIndex].id}',
      ),
    ),
  );
}

class PhotoAssetScreen extends StatefulWidget {
  const PhotoAssetScreen({
    super.key,
    required this.client,
    required this.photos,
    required this.assets,
    required this.initialIndex,
  });

  final ImmichApiClient client;
  final PhotosLibraryService photos;
  final List<ImmichAsset> assets;
  final int initialIndex;

  @override
  State<PhotoAssetScreen> createState() => _PhotoAssetScreenState();
}

class _PhotoAssetScreenState extends State<PhotoAssetScreen>
    with SingleTickerProviderStateMixin {
  late int _index;
  ImmichAsset? _detail;
  bool _loadingDetail = false;
  bool _imageTransitioning = false;
  late final AnimationController _fade;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.assets.length - 1);
    _fade = AnimationController(
      vsync: this,
      duration: kProgressiveFadeInDuration,
      value: 1,
    );
    unawaited(_refreshDetail());
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  ImmichAsset get _current => widget.assets[_index];

  bool get _canGoPrev => _index > 0;
  bool get _canGoNext => _index < widget.assets.length - 1;

  Future<void> _goTo(int next) async {
    if (next == _index || next < 0 || next >= widget.assets.length) return;
    setState(() => _imageTransitioning = true);
    await _fade.animateTo(0, duration: kProgressiveFadeOutDuration);
    if (!mounted) return;
    setState(() => _index = next);
    await _refreshDetail();
    if (!mounted) return;
    await _fade.animateTo(1, duration: kProgressiveFadeInDuration);
    if (mounted) setState(() => _imageTransitioning = false);
  }

  Future<void> _refreshDetail() async {
    setState(() => _loadingDetail = true);
    try {
      final d = await widget.photos.loadAsset(_current.id);
      if (!mounted) return;
      setState(() => _detail = d);
    } catch (_) {
      /* keep list row */
    } finally {
      if (mounted) setState(() => _loadingDetail = false);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft && _canGoPrev) {
      unawaited(_goTo(_index - 1));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight && _canGoNext) {
      unawaited(_goTo(_index + 1));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final asset = _detail ?? _current;
    final accent = LibrarySection.photos.accent;
    return Theme(
      data: themeForLibrarySection(Theme.of(context), LibrarySection.photos),
      child: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black87,
            title: Text(
              asset.displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              IconButton(
                tooltip: 'Previous',
                onPressed: _canGoPrev ? () => unawaited(_goTo(_index - 1)) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              IconButton(
                tooltip: 'Next',
                onPressed: _canGoNext ? () => unawaited(_goTo(_index + 1)) : null,
                icon: const Icon(Icons.chevron_right),
              ),
              if (_loadingDetail)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: HomeCinemaLoader(
                    size: HomeCinemaLoaderSize.small,
                    color: Colors.white70,
                  ),
                ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    FadeTransition(
                      opacity: _fade,
                      child: InteractiveViewer(
                        minScale: 0.5,
                        maxScale: 4,
                        child: Center(
                          child: ImmichRemoteImage(
                            client: widget.client,
                            assetId: _current.id,
                            useOriginal: true,
                            fit: BoxFit.contain,
                            placeholder: const Center(
                              child: HomeCinemaLoader(
                                size: HomeCinemaLoaderSize.medium,
                                color: Colors.white70,
                              ),
                            ),
                            error: Icon(
                              Icons.broken_image_outlined,
                              size: 64,
                              color: accent.withValues(alpha: 0.6),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_imageTransitioning)
                      const Center(
                        child: HomeCinemaLoader(
                          size: HomeCinemaLoaderSize.large,
                          color: Colors.white70,
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                width: double.infinity,
                color: Colors.black87,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_index + 1} / ${widget.assets.length}',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            color: Colors.white70,
                          ),
                    ),
                    if (asset.sortDate != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        asset.sortDate!.toLocal().toString().split('.').first,
                        style: const TextStyle(color: Colors.white60),
                      ),
                    ],
                    if (asset.exifInfo?['city'] != null ||
                        asset.exifInfo?['country'] != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        [
                          asset.exifInfo?['city'],
                          asset.exifInfo?['country'],
                        ].whereType<String>().join(', '),
                        style: const TextStyle(color: Colors.white60),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
