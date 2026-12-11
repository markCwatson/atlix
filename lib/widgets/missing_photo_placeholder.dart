import 'package:flutter/material.dart';

/// Shown in place of a saved identification's photo when the file is truly
/// gone (it could not be found anywhere, even after migration).
class MissingPhotoPlaceholder extends StatelessWidget {
  const MissingPhotoPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('missing-photo'),
      color: Colors.grey[850],
      alignment: Alignment.center,
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.broken_image_outlined, color: Colors.white38, size: 48),
          SizedBox(height: 8),
          Text(
            'Photo no longer available',
            style: TextStyle(color: Colors.white54, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
