import 'package:flutter/material.dart';

import '../auth/auth_controller.dart';
import '../api/homecinema_client.dart';
import '../theme/app_spacing.dart';
import 'login_screen.dart';

Future<void> showAccountSettingsSheet({
  required BuildContext context,
  required AuthController auth,
  required HomeCinemaClient client,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF141820),
    builder: (ctx) => AccountSettingsSheet(auth: auth, client: client),
  );
}

class AccountSettingsSheet extends StatefulWidget {
  const AccountSettingsSheet({
    super.key,
    required this.auth,
    required this.client,
  });

  final AuthController auth;
  final HomeCinemaClient client;

  @override
  State<AccountSettingsSheet> createState() => _AccountSettingsSheetState();
}

class _AccountSettingsSheetState extends State<AccountSettingsSheet> {
  late final TextEditingController _baseUrl;
  bool _saving = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _baseUrl = TextEditingController(text: widget.auth.effectiveBaseUrl());
  }

  @override
  void dispose() {
    _baseUrl.dispose();
    super.dispose();
  }

  Future<void> _saveBase() async {
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      final base = _baseUrl.text.trim().replaceAll(RegExp(r'/+$'), '');
      await widget.auth.saveBaseUrlOverride(base);
      widget.client.setBase(base);
      await widget.auth.logout();
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _signOut() async {
    setState(() => _saving = true);
    try {
      await widget.auth.logout();
      if (!mounted) return;
      Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.auth.user;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(
        left: AppSpacing.panelInset,
        right: AppSpacing.panelInset,
        top: 20,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Account & server',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            user?.email ?? 'Signed in',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 20),
          Text('Server URL', style: TextStyle(color: scheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          TextField(
            controller: _baseUrl,
            enabled: !_saving,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              ActionChip(
                label: const Text('Public'),
                onPressed: _saving
                    ? null
                    : () => setState(
                          () => _baseUrl.text = kDefaultPublicBaseUrl,
                        ),
              ),
              ActionChip(
                label: const Text('LAN'),
                onPressed: _saving
                    ? null
                    : () =>
                        setState(() => _baseUrl.text = kDefaultLanBaseUrl),
              ),
            ],
          ),
          if (_message != null) ...[
            const SizedBox(height: 8),
            Text(_message!, style: TextStyle(color: scheme.error)),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _saving ? null : _saveBase,
            child: const Text('Save & re-login'),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _saving ? null : _signOut,
            child: Text(
              'Sign out',
              style: TextStyle(color: scheme.error),
            ),
          ),
        ],
      ),
    );
  }
}
