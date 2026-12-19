import 'package:flutter/material.dart';

/// Shows Cast devices. The dialog opens immediately; [loadDevices] runs in the background.
Future<Map<String, dynamic>?> showCastDevicePicker(
  BuildContext context, {
  required Future<List<Map<String, dynamic>>> Function() loadDevices,
}) async {
  return showDialog<Map<String, dynamic>>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    builder: (ctx) => _CastDevicePickerDialog(loadDevices: loadDevices),
  );
}

class _CastDevicePickerDialog extends StatefulWidget {
  const _CastDevicePickerDialog({required this.loadDevices});

  final Future<List<Map<String, dynamic>>> Function() loadDevices;

  @override
  State<_CastDevicePickerDialog> createState() =>
      _CastDevicePickerDialogState();
}

class _CastDevicePickerDialogState extends State<_CastDevicePickerDialog> {
  late Future<List<Map<String, dynamic>>> _devicesFuture;

  @override
  void initState() {
    super.initState();
    _devicesFuture = widget.loadDevices();
  }

  void _retryDiscovery() {
    setState(() {
      _devicesFuture = widget.loadDevices();
    });
  }

  @override
  Widget build(BuildContext context) {
    return SimpleDialog(
      title: const Text('Play on TV'),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Text(
            'Device names match Google Home. Pick your TV or speaker.',
            style: TextStyle(fontSize: 13),
          ),
        ),
        FutureBuilder<List<Map<String, dynamic>>>(
          future: _devicesFuture,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 28, horizontal: 24),
                child: Center(
                  child: SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  ),
                ),
              );
            }
            if (snap.hasError) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Could not discover Cast devices.\n${snap.error}',
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _retryDiscovery,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              );
            }
            final devices = snap.data ?? const [];
            if (devices.isEmpty) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'No Chromecast or Google TV found on your LAN. '
                      'Names come from Google Home (not the TV brand). '
                      'Check Docker host mode on the server, or add CAST_DEVICE_HOSTS=My TV|ip to .env.',
                      style: TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _retryDiscovery,
                      child: const Text('Search again'),
                    ),
                  ],
                ),
              );
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final d in devices)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, d),
                    child: ListTile(
                      leading: const Icon(Icons.cast),
                      title: Text('${d['name'] ?? 'Cast device'}'),
                      subtitle: Text('${d['host'] ?? ''}'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
              ],
            );
          },
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context),
          child: const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('Cancel'),
          ),
        ),
      ],
    );
  }
}
