import 'package:flutter/material.dart';

/// Which TV metadata translation batch the server should run.
enum MetadataTranslateScope {
  episode,
  season,
  show,
}

extension MetadataTranslateScopeLabel on MetadataTranslateScope {
  String get menuLabel {
    switch (this) {
      case MetadataTranslateScope.episode:
        return 'This episode';
      case MetadataTranslateScope.season:
        return 'This season';
      case MetadataTranslateScope.show:
        return 'Whole show (+ all episodes)';
    }
  }
}

/// Popup menu for TV translation scope selection.
class TranslateScopeMenu extends StatelessWidget {
  const TranslateScopeMenu({
    super.key,
    required this.enabled,
    required this.availableScopes,
    required this.onScopeSelected,
    this.busy = false,
    this.icon = Icons.translate,
    this.buttonLabel = 'Translate to English',
    this.scopeOrder,
  });

  final bool enabled;
  final bool busy;
  final Set<MetadataTranslateScope> availableScopes;
  final ValueChanged<MetadataTranslateScope> onScopeSelected;
  final IconData icon;
  final String buttonLabel;
  /// When set, controls menu item order (e.g. show before episode on show hubs).
  final List<MetadataTranslateScope>? scopeOrder;

  @override
  Widget build(BuildContext context) {
    if (!enabled) {
      return const SizedBox.shrink();
    }

    if (availableScopes.isEmpty) {
      return OutlinedButton.icon(
        onPressed: null,
        icon: Icon(icon),
        label: Text(buttonLabel),
      );
    }

    final order = scopeOrder ?? MetadataTranslateScope.values;
    final scopes = order.where(availableScopes.contains).toList();

    if (scopes.length == 1) {
      final only = scopes.first;
      return OutlinedButton.icon(
        onPressed: busy ? null : () => onScopeSelected(only),
        icon: busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(icon),
        label: Text(buttonLabel),
      );
    }

    return MenuAnchor(
      builder: (context, controller, child) {
        return OutlinedButton.icon(
          onPressed: busy
              ? null
              : () {
                  if (controller.isOpen) {
                    controller.close();
                  } else {
                    controller.open();
                  }
                },
          icon: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(icon),
          label: Text(buttonLabel),
        );
      },
      menuChildren: [
        for (final scope in scopes)
          MenuItemButton(
            onPressed: busy ? null : () => onScopeSelected(scope),
            child: Text(scope.menuLabel),
          ),
      ],
    );
  }
}

/// Default scopes exposed when the server supports the full translation API.
Set<MetadataTranslateScope> defaultTranslateScopesFromCapabilities(
  Map<String, dynamic>? caps,
) {
  if (caps == null || caps['ok'] != true) {
    return {};
  }
  final raw = caps['scopes'];
  if (raw is! List) {
    return {};
  }
  final out = <MetadataTranslateScope>{};
  for (final s in raw) {
    switch ('$s') {
      case 'episode':
        out.add(MetadataTranslateScope.episode);
      case 'season':
        out.add(MetadataTranslateScope.season);
      case 'show':
        out.add(MetadataTranslateScope.show);
    }
  }
  return out;
}
