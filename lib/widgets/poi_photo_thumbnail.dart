import 'dart:io';

import 'package:flutter/material.dart';

import 'missing_photo_placeholder.dart';

/// Rounded photo shown in a waypoint's detail sheet. Tapping it opens the
/// full photo; a photo that is gone shows a placeholder instead of failing.
class PoiPhotoThumbnail extends StatelessWidget {
  final String photoPath;
  final VoidCallback onTap;
  final double height;

  const PoiPhotoThumbnail({
    super.key,
    required this.photoPath,
    required this.onTap,
    this.height = 200,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const ValueKey('poi-photo'),
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.file(
          File(photoPath),
          height: height,
          width: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) =>
              SizedBox(height: height, child: const MissingPhotoPlaceholder()),
        ),
      ),
    );
  }
}
