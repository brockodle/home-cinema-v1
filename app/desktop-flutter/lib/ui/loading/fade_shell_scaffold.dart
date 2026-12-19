import 'package:flutter/material.dart';

/// Library shell with static deep-space background (replaces StarfieldScaffold).
const Color kHomeCinemaShellBackground = Color(0xFF0A0C12);

class FadeShellScaffold extends StatelessWidget {
  const FadeShellScaffold({
    super.key,
    this.appBar,
    required this.body,
    this.floatingActionButton,
    this.extendBodyBehindAppBar = true,
  });

  final PreferredSizeWidget? appBar;
  final Widget body;
  final Widget? floatingActionButton;
  final bool extendBodyBehindAppBar;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kHomeCinemaShellBackground,
      extendBodyBehindAppBar: extendBodyBehindAppBar,
      appBar: appBar,
      floatingActionButton: floatingActionButton,
      body: body,
    );
  }
}
