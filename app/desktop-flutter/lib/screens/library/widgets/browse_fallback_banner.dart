import 'package:flutter/material.dart';

import '../browse/library_browse_common.dart';

class BrowseFallbackBanner extends StatelessWidget {
  const BrowseFallbackBanner({super.key, required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF3A2A14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.cloud_off_outlined,
              size: 18,
              color: Color(0xFFE8A849),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Browse API unavailable — showing local catalog. '
                '${libraryBrowseErrorMessage(error)}',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
