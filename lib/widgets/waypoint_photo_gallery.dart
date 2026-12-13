import 'dart:io';

import 'package:flutter/material.dart';

import 'missing_photo_placeholder.dart';

/// Fullscreen, swipeable viewer for a waypoint's photos (pinch to zoom).
class WaypointPhotoGallery extends StatefulWidget {
  final List<String> photoPaths;
  final int initialIndex;

  const WaypointPhotoGallery({
    super.key,
    required this.photoPaths,
    this.initialIndex = 0,
  });

  static Future<void> open(
    BuildContext context,
    List<String> photoPaths, {
    int initialIndex = 0,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WaypointPhotoGallery(
          photoPaths: List.of(photoPaths),
          initialIndex: initialIndex,
        ),
      ),
    );
  }

  @override
  State<WaypointPhotoGallery> createState() => _WaypointPhotoGalleryState();
}

class _WaypointPhotoGalleryState extends State<WaypointPhotoGallery> {
  late int _index = widget.initialIndex.clamp(
    0,
    widget.photoPaths.isEmpty ? 0 : widget.photoPaths.length - 1,
  );
  late final PageController _controller = PageController(initialPage: _index);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.photoPaths.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        iconTheme: const IconThemeData(color: Colors.white),
        title: count > 1
            ? Text(
                '${_index + 1} of $count',
                style: const TextStyle(color: Colors.white, fontSize: 16),
              )
            : null,
      ),
      body: PageView.builder(
        key: const ValueKey('waypoint-photo-gallery'),
        controller: _controller,
        itemCount: count,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (_, i) => Center(
          child: InteractiveViewer(
            child: Image.file(
              File(widget.photoPaths[i]),
              errorBuilder: (_, _, _) => const MissingPhotoPlaceholder(),
            ),
          ),
        ),
      ),
    );
  }
}
