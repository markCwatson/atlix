import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../models/campsite.dart';
import '../../services/camping/camping_storage_service.dart';
import '../../services/saved_photo_store.dart';

/// Private user-saved campsites (My Camps) with name, notes, 1–5 star rating,
/// and optional local photo.
class MyCampsScreen extends StatefulWidget {
  final double defaultLat;
  final double defaultLon;
  final CampingStorageService? storage;
  final ValueChanged<Campsite>? onShowOnMap;
  final VoidCallback? onChanged;

  const MyCampsScreen({
    super.key,
    required this.defaultLat,
    required this.defaultLon,
    this.storage,
    this.onShowOnMap,
    this.onChanged,
  });

  @override
  State<MyCampsScreen> createState() => _MyCampsScreenState();
}

class _MyCampsScreenState extends State<MyCampsScreen> {
  CampingStorageService get _storage =>
      widget.storage ?? CampingStorageService.instance;
  List<Campsite> _camps = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final camps = await _storage.loadMyCamps();
    if (!mounted) return;
    setState(() {
      _camps = camps;
      _loading = false;
    });
  }

  Future<void> _openEditor([Campsite? existing]) async {
    final result = await showModalBottomSheet<Campsite>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => _MyCampEditorSheet(
        existing: existing,
        defaultLat: widget.defaultLat,
        defaultLon: widget.defaultLon,
      ),
    );
    if (result == null) return;
    await _storage.saveMyCamp(result);
    widget.onChanged?.call();
    await _reload();
  }

  Future<void> _delete(Campsite camp) async {
    await _storage.deleteMyCamp(camp.id);
    if (camp.photoPath != null && camp.photoPath!.isNotEmpty) {
      await SavedPhotoStore.waypoints.delete(camp.photoPath!);
    }
    widget.onChanged?.call();
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('My Camps')),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('add-my-camp-btn'),
        onPressed: () => _openEditor(),
        icon: const Icon(Icons.add_location_alt),
        label: const Text('Add Camp'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _camps.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Save your own private camp spots with notes, a rating, and a photo. They stay on your device and work offline.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white54),
                ),
              ),
            )
          : ListView.separated(
              itemCount: _camps.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final c = _camps[i];
                return ListTile(
                  leading: const Icon(Icons.push_pin, color: Colors.cyanAccent),
                  title: Text(c.name),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (c.rating != null && c.rating! > 0)
                        Row(
                          children: List.generate(
                            5,
                            (idx) => Icon(
                              idx < c.rating! ? Icons.star : Icons.star_border,
                              size: 14,
                              color: Colors.amberAccent,
                            ),
                          ),
                        ),
                      if (c.notes != null && c.notes!.isNotEmpty)
                        Text(
                          c.notes!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                    ],
                  ),
                  onTap: () {
                    if (widget.onShowOnMap != null) {
                      Navigator.of(context).pop();
                      widget.onShowOnMap!(c);
                    } else {
                      _openEditor(c);
                    }
                  },
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () => _openEditor(c),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                        onPressed: () => _delete(c),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class _MyCampEditorSheet extends StatefulWidget {
  final Campsite? existing;
  final double defaultLat;
  final double defaultLon;

  const _MyCampEditorSheet({
    this.existing,
    required this.defaultLat,
    required this.defaultLon,
  });

  @override
  State<_MyCampEditorSheet> createState() => _MyCampEditorSheetState();
}

class _MyCampEditorSheetState extends State<_MyCampEditorSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _notesCtrl;
  late CampsiteType _type;
  late int _rating;
  String? _photoPath;
  File? _photoFile;
  late final String _id;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _id = e?.id ?? 'my_${const Uuid().v4()}';
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _notesCtrl = TextEditingController(text: e?.notes ?? '');
    _type = e?.type ?? CampsiteType.primitiveDispersed;
    _rating = e?.rating ?? 0;
    _photoPath = e?.photoPath;
    _resolveExistingPhoto();
  }

  Future<void> _resolveExistingPhoto() async {
    if (_photoPath == null) return;
    final f = await SavedPhotoStore.waypoints.find(_photoPath!);
    if (mounted && f != null) setState(() => _photoFile = f);
  }

  Future<void> _pickPhoto() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 82,
      maxWidth: 1600,
    );
    if (picked == null) return;
    final savedName = await SavedPhotoStore.waypoints.importPhoto(picked.path, _id);
    final f = await SavedPhotoStore.waypoints.find(savedName);
    if (!mounted) return;
    setState(() {
      _photoPath = savedName;
      _photoFile = f;
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _save() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    final e = widget.existing;
    final camp = Campsite(
      id: _id,
      source: CampsiteSource.myCamp,
      name: name,
      type: _type,
      fee: CampsiteFee.free,
      lat: e?.lat ?? widget.defaultLat,
      lon: e?.lon ?? widget.defaultLon,
      agency: 'My Camp',
      notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
      rating: _rating > 0 ? _rating : null,
      photoPath: _photoPath,
      createdAt: e?.createdAt ?? DateTime.now(),
    );
    Navigator.of(context).pop(camp);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          20 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.existing == null ? 'Add My Camp' : 'Edit My Camp',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('my-camp-name-field'),
              controller: _nameCtrl,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'Camp name',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('my-camp-notes-field'),
              controller: _notesCtrl,
              maxLines: 3,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'Notes (level ground, cell signal, water...)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Primitive / Dispersed'),
                  selected: _type == CampsiteType.primitiveDispersed,
                  onSelected: (_) =>
                      setState(() => _type = CampsiteType.primitiveDispersed),
                ),
                ChoiceChip(
                  label: const Text('Developed'),
                  selected: _type == CampsiteType.developed,
                  onSelected: (_) =>
                      setState(() => _type = CampsiteType.developed),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('Rating:', style: TextStyle(color: Colors.white70)),
                const SizedBox(width: 8),
                ...List.generate(
                  5,
                  (i) => IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    icon: Icon(
                      i < _rating ? Icons.star : Icons.star_border,
                      color: Colors.amberAccent,
                    ),
                    onPressed: () => setState(() => _rating = i + 1),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _pickPhoto,
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: Text(_photoPath == null ? 'Add Photo' : 'Change Photo'),
                ),
                if (_photoPath != null) ...[
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => setState(() {
                      _photoPath = null;
                      _photoFile = null;
                    }),
                    child: const Text('Remove'),
                  ),
                ],
              ],
            ),
            if (_photoFile != null) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  _photoFile!,
                  height: 120,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('save-my-camp-btn'),
                onPressed: _save,
                child: const Text('Save Camp'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
