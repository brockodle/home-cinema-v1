import 'dart:async';

import 'package:flutter/material.dart';

import 'api/tv_client.dart';
import 'config/server_config.dart';
import 'screens/home_screen.dart';
import 'screens/setup_screen.dart';

class HomeCinemaTvApp extends StatefulWidget {
  const HomeCinemaTvApp({super.key});

  @override
  State<HomeCinemaTvApp> createState() => _HomeCinemaTvAppState();
}

class _HomeCinemaTvAppState extends State<HomeCinemaTvApp> {
  TvClient? _client;
  bool _booting = true;

  @override
  void initState() {
    super.initState();
    unawaited(_boot());
  }

  Future<void> _boot() async {
    final url = await ServerConfig.loadServerUrl();
    if (url != null) {
      try {
        final client = TvClient(base: url);
        await client.health();
        if (mounted) {
          setState(() {
            _client = client;
            _booting = false;
          });
          return;
        }
      } catch (_) {}
    }
    if (mounted) setState(() => _booting = false);
  }

  void _onConnected(TvClient client) {
    setState(() => _client = client);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Home Cinema',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF58A6FF),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: _booting
          ? const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            )
          : _client == null
              ? SetupScreen(onConnected: _onConnected)
              : HomeScreen(client: _client!),
    );
  }
}
