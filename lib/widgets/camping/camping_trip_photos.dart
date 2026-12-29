import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/saved_photo_store.dart';
import '../waypoint_photo_gallery.dart';

/// Picks a photo and returns its temporary path, or null.
typedef CampingPhotoPicker = Future<String?> Function(ImageSource source);

/// Same picker settings as waypoint photos.
Future<String?> pickCampingPhoto(ImageSource source) async {
  final x = await ImagePicker().pickImage(
    source: source,
    maxWidth: 1920,
    imageQuality: 85,
  );
  return x?.path;
}

Future<ImageSource?> chooseCampingPhotoSource(BuildContext context) =>
    showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: const Color(0xFF2C2C2E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('camping-photo-camera'),
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Camera'),
              onTap: () => Navigator.pop(c, ImageSource.camera),
            ),
            ListTile(
              key: const Key('camping-photo-library'),
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Library'),
              onTap: () => Navigator.pop(c, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );

/// One stored trip photo.
class CampingPhotoThumb extends StatefulWidget {
  final String name;
  final SavedPhotoStore store;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  const CampingPhotoThumb({
    super.key,
    required this.name,
    required this.store,
    required this.onTap,
    this.onRemove,
  });

  @override
  State<CampingPhotoThumb> createState() => _CampingPhotoThumbState();
}

class _CampingPhotoThumbState extends State<CampingPhotoThumb> {
  late Future<File?> _file = _find();

  Future<File?> _find() async {
    try {
      return await widget.store.find(widget.name);
    } catch (_) {
      return null;
    }
  }

  @override
  void didUpdateWidget(CampingPhotoThumb old) {
    super.didUpdateWidget(old);
    if (old.name != widget.name) _file = _find();
  }

  @override
  Widget build(BuildContext context) {
    const missing = ColoredBox(
      color: Color(0xFF303030),
      child: Center(
        child: Icon(Icons.broken_image_outlined, color: Colors.white38),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: widget.onTap,
            child: FutureBuilder<File?>(
              future: _file,
              builder: (_, snap) {
                final f = snap.data;
                if (snap.connectionState != ConnectionState.done) {
                  return const ColoredBox(color: Color(0xFF242424));
                }
                if (f == null) return missing;
                return Image.file(
                  f,
                  fit: BoxFit.cover,
                  cacheWidth: 400,
                  errorBuilder: (_, _, _) => missing,
                );
              },
            ),
          ),
          if (widget.onRemove != null)
            Positioned(
              top: 2,
              right: 2,
              child: IconButton(
                tooltip: 'Remove photo',
                visualDensity: VisualDensity.compact,
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                icon: const Icon(Icons.close, size: 16, color: Colors.white),
                onPressed: widget.onRemove,
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> openCampingPhoto(
  BuildContext context,
  SavedPhotoStore store,
  List<String> names,
  int index,
) async {
  final paths = <String>[];
  for (final n in names) {
    try {
      paths.add(await store.displayPath(n));
    } catch (_) {
      paths.add(n);
    }
  }
  if (!context.mounted) return;
  await WaypointPhotoGallery.open(context, paths, initialIndex: index);
}

/// Full grid of a trip's photos.
class CampingPhotoGalleryScreen extends StatefulWidget {
  final List<String> Function() photos;
  final SavedPhotoStore store;
  final Future<void> Function()? onAdd;
  final Future<void> Function(String name) onRemove;

  const CampingPhotoGalleryScreen({
    super.key,
    required this.photos,
    required this.store,
    required this.onAdd,
    required this.onRemove,
  });

  @override
  State<CampingPhotoGalleryScreen> createState() =>
      _CampingPhotoGalleryScreenState();
}

class _CampingPhotoGalleryScreenState extends State<CampingPhotoGalleryScreen> {
  Future<void> _remove(String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove photo?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('camping-photo-remove-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.onRemove(name);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.photos();
    final add = widget.onAdd;
    return Scaffold(
      appBar: AppBar(title: Text('Trip photos (${photos.length})')),
      floatingActionButton: add == null
          ? null
          : FloatingActionButton.extended(
              key: const Key('camping-gallery-add'),
              onPressed: () async {
                await add();
                if (mounted) setState(() {});
              },
              icon: const Icon(Icons.add_a_photo_outlined),
              label: const Text('Add photo'),
            ),
      body: photos.isEmpty
          ? const Center(
              child: Text(
                'No photos yet',
                style: TextStyle(color: Colors.white54),
              ),
            )
          : GridView.builder(
              key: const Key('camping-photo-grid'),
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 200,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
              ),
              itemCount: photos.length,
              itemBuilder: (_, i) => CampingPhotoThumb(
                key: ValueKey('camping-gallery-photo-$i'),
                name: photos[i],
                store: widget.store,
                onTap: () => openCampingPhoto(context, widget.store, photos, i),
                onRemove: () => _remove(photos[i]),
              ),
            ),
    );
  }
}
