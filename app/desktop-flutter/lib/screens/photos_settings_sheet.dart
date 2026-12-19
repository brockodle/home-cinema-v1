import 'dart:async';

import 'package:flutter/material.dart';

import '../config/immich_config.dart';
import '../photos/photos_library_service.dart';
import '../theme/app_spacing.dart';

Future<void> showPhotosSettingsSheet(
  BuildContext context, {
  required PhotosLibraryService photos,
  required VoidCallback onSaved,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => PhotosSettingsSheet(
      photos: photos,
      onSaved: () {
        onSaved();
        Navigator.of(ctx).pop();
      },
    ),
  );
}

class PhotosSettingsSheet extends StatefulWidget {
  const PhotosSettingsSheet({
    super.key,
    required this.photos,
    required this.onSaved,
  });

  final PhotosLibraryService photos;
  final VoidCallback onSaved;

  @override
  State<PhotosSettingsSheet> createState() => _PhotosSettingsSheetState();
}

class _PhotosSettingsSheetState extends State<PhotosSettingsSheet> {
  late final TextEditingController _keyCtrl;
  late final TextEditingController _baseCtrl;
  bool _obscureKey = true;
  bool _envKeyActive = false;
  bool _testing = false;
  bool _saving = false;
  String? _testMessage;
  bool? _testOk;

  @override
  void initState() {
    super.initState();
    _keyCtrl = TextEditingController();
    _baseCtrl = TextEditingController();
    unawaited(_loadFields());
  }

  Future<void> _loadFields() async {
    await widget.photos.settings.ensureLoaded();
    if (!mounted) return;
    final envKey = immichApiKeyFromEnv();
    final storedKey = widget.photos.settings.cachedApiKey ?? '';
    _envKeyActive = envKey.isNotEmpty;
    _keyCtrl.text = envKey.isNotEmpty ? envKey : storedKey;
    _baseCtrl.text =
        widget.photos.settings.cachedBaseUrlOverride ??
            immichBaseUrlFromEnv();
    setState(() {});
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _baseCtrl.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testMessage = null;
      _testOk = null;
    });
    final key = _keyCtrl.text.trim();
    final envKey = immichApiKeyFromEnv();
    if (key.isNotEmpty && key != envKey) {
      await widget.photos.settings.saveApiKey(key);
    }
    await widget.photos.settings.saveBaseUrlOverride(
      _baseCtrl.text.trim().isEmpty ? null : _baseCtrl.text.trim(),
    );
    await widget.photos.refreshConfiguration();
    final result = await widget.photos.testConnection();
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testOk = result.ok;
      _testMessage = result.ok
          ? 'Connected (${result.config?['version'] ?? result.ping?['res'] ?? 'ok'})'
          : (result.error ?? 'Connection failed');
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final keyText = _keyCtrl.text.trim();
    final envKey = immichApiKeyFromEnv();
    if (keyText.isNotEmpty && keyText != envKey) {
      await widget.photos.settings.saveApiKey(keyText);
    }
    final base = _baseCtrl.text.trim();
    await widget.photos.settings.saveBaseUrlOverride(
      base.isEmpty ? null : base,
    );
    await widget.photos.refreshConfiguration();
    if (!mounted) return;
    setState(() => _saving = false);
    widget.onSaved();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.pageH,
        0,
        AppSpacing.pageH,
        16 + bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Immich Photos',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              'API key is sent as x-api-key header. Default base URL is '
              '{Home Cinema host}/api.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _keyCtrl,
              obscureText: _obscureKey,
              decoration: InputDecoration(
                labelText: 'Immich API key',
                helperText: _envKeyActive
                    ? 'Using IMMICH_API_KEY from .env'
                    : null,
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureKey ? Icons.visibility : Icons.visibility_off,
                  ),
                  onPressed: () => setState(() => _obscureKey = !_obscureKey),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _baseCtrl,
              decoration: const InputDecoration(
                labelText: 'API base URL override (optional)',
                hintText: 'http://nas.example:2283/api',
                border: OutlineInputBorder(),
              ),
            ),
            if (_testMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                _testMessage!,
                style: TextStyle(
                  color: _testOk == true ? Colors.greenAccent : Colors.orange,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _testing ? null : _test,
                  icon: _testing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.link),
                  label: const Text('Test connection'),
                ),
                const SizedBox(width: 12),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Saving…' : 'Save'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class PhotosSetupPanel extends StatelessWidget {
  const PhotosSetupPanel({
    super.key,
    required this.onOpenSettings,
  });

  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.pageH),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.photo_library_outlined,
              size: 64,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text(
              'Connect Immich',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              'Add your Immich external-app API key to browse photos from '
              'the same host as Home Cinema ({host}/api), or set '
              'IMMICH_API_KEY in .env.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onOpenSettings,
              icon: const Icon(Icons.settings),
              label: const Text('Photos settings'),
            ),
          ],
        ),
      ),
    );
  }
}
