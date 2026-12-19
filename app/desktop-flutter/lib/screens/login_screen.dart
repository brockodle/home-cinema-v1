import 'package:flutter/material.dart';

import '../auth/auth_controller.dart';
import '../api/homecinema_client.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';

const kDefaultPublicBaseUrl = 'https://cinema.example.com';
const kDefaultLanBaseUrl = 'http://nas.example:8787';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.auth,
    required this.client,
  });

  final AuthController auth;
  final HomeCinemaClient client;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final TextEditingController _email;
  late final TextEditingController _password;
  late final TextEditingController _baseUrl;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _email = TextEditingController();
    _password = TextEditingController();
    _baseUrl = TextEditingController(text: widget.auth.effectiveBaseUrl());
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _baseUrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final base = _baseUrl.text.trim().replaceAll(RegExp(r'/+$'), '');
      await widget.auth.saveBaseUrlOverride(base);
      widget.client.setBase(base);
      await widget.auth.login(_email.text, _password.text);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is HomeCinemaHttpException ? e.shortMessage : '$e';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: const Color(0xFF0A0C10),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.panelInset),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Home Cinema',
                  textAlign: TextAlign.center,
                  style: homeCinemaDisplayStyle(
                    fontSize: 32,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Sign in with your Home Cinema account',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                if (widget.auth.sessionExpired) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Session expired — sign in again.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.error),
                  ),
                ],
                const SizedBox(height: 28),
                Text('Server URL', style: TextStyle(color: scheme.onSurfaceVariant)),
                const SizedBox(height: 6),
                TextField(
                  controller: _baseUrl,
                  enabled: !_busy,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    ActionChip(
                      label: const Text('Public'),
                      onPressed: _busy
                          ? null
                          : () => setState(
                                () => _baseUrl.text = kDefaultPublicBaseUrl,
                              ),
                    ),
                    ActionChip(
                      label: const Text('LAN'),
                      onPressed: _busy
                          ? null
                          : () => setState(
                                () => _baseUrl.text = kDefaultLanBaseUrl,
                              ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text('Email', style: TextStyle(color: scheme.onSurfaceVariant)),
                const SizedBox(height: 6),
                TextField(
                  controller: _email,
                  enabled: !_busy,
                  autofillHints: const [AutofillHints.email],
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: 12),
                Text('Password', style: TextStyle(color: scheme.onSurfaceVariant)),
                const SizedBox(height: 6),
                TextField(
                  controller: _password,
                  enabled: !_busy,
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _submit(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(color: scheme.error),
                  ),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: _busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Sign in'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
