import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/catalog_poster_uri.dart';
import 'homecinema_remote_image.dart';

/// Netflix-style horizontal cast row with headshots.
class CastHeadshotRow extends StatelessWidget {
  const CastHeadshotRow({
    super.key,
    required this.client,
    required this.cast,
    this.title = 'Cast',
    this.height = 168,
    this.avatarSize = 72,
    this.itemWidth = 88,
    this.titleStyle,
    this.nameColor,
    this.roleColor,
    this.avatarBackground,
  });

  final HomeCinemaClient client;
  final List<Map<String, String>> cast;
  final String title;
  final double height;
  final double avatarSize;
  final double itemWidth;
  final TextStyle? titleStyle;
  final Color? nameColor;
  final Color? roleColor;
  final Color? avatarBackground;

  @override
  Widget build(BuildContext context) {
    if (cast.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final onBg = nameColor ?? cs.onSurface;
    final onBgMuted = roleColor ?? cs.onSurfaceVariant;
    final glass = avatarBackground ?? cs.surfaceContainerHighest;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: titleStyle ??
              Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: height,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: cast.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (context, i) {
              final c = cast[i];
              final name = c['name'] ?? '';
              final role = c['role'] ?? '';
              final initial =
                  name.isNotEmpty ? name[0].toUpperCase() : '?';
              final profileRemote = c['profileUrl'] ?? '';
              final profileImg = resolveCatalogCachedImageUri(
                    client,
                    (c['profileLocalKey'] ?? '').isNotEmpty
                        ? c['profileLocalKey']
                        : null,
                  ) ??
                  (profileRemote.isNotEmpty ? profileRemote : '');

              Widget avatarChild;
              if (profileImg.isNotEmpty &&
                  (profileImg.startsWith('http://') ||
                      profileImg.startsWith('https://'))) {
                avatarChild = HomeCinemaRemoteImage(
                  client: client,
                  url: profileImg,
                  fit: BoxFit.cover,
                  width: avatarSize,
                  height: avatarSize,
                  fetchTimeout: const Duration(seconds: 45),
                  placeholder: _initialAvatar(glass, initial, onBg, avatarSize),
                  error: _initialAvatar(glass, initial, onBg, avatarSize),
                );
              } else {
                avatarChild = _initialAvatar(glass, initial, onBg, avatarSize);
              }

              return SizedBox(
                width: itemWidth,
                child: Column(
                  children: [
                    ClipOval(
                      child: SizedBox(
                        width: avatarSize,
                        height: avatarSize,
                        child: avatarChild,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                        color: onBg,
                      ),
                    ),
                    if (role.isNotEmpty)
                      Text(
                        role,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          color: onBgMuted,
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  static Widget _initialAvatar(
    Color glass,
    String initial,
    Color onBg,
    double size,
  ) {
    return ColoredBox(
      color: glass,
      child: Center(
        child: Text(
          initial,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: size * 0.38,
            color: onBg,
          ),
        ),
      ),
    );
  }
}
