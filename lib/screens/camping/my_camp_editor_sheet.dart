import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../models/campsite.dart';
import '../../services/camping/my_camp_pick_controller.dart';
import '../../services/saved_photo_store.dart';
import '../../services/backup/share_data.dart';
import '../../widgets/camping/my_camp_pick_banner.dart';
import '../share_items_screen.dart';

/// Opens the My Camp editor for [draft]. Returns null when dismissed.
Future<MyCampEditorResult?> showMyCampEditor(
  BuildContext context,
  MyCampDraft draft, {
  bool allowChangeLocation = true,
  bool showCancel = false,
}) => showModalBottomSheet<MyCampEditorResult>(
  context: context,
  isScrollControlled: true,
  backgroundColor: Colors.grey[900],
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
  ),
  builder: (_) => MyCampEditorSheet(
    draft: draft,
    allowChangeLocation: allowChangeLocation,
    showCancel: showCancel,
  ),
);

/// My Camp editor: name, notes, type, rating, photo and the camp's location
/// (coordinates plus "Change location", which reopens pick-on-map mode).
class MyCampEditorSheet extends StatefulWidget {
  final MyCampDraft draft;

  /// False when no map is available to pick on (hides "Change location").
  final bool allowChangeLocation;

  /// Adds a Cancel button under Save Camp.
  final bool showCancel;

  const MyCampEditorSheet({
    super.key,
    required this.draft,
    this.allowChangeLocation = true,
    this.showCancel = false,
  });

  @override
  State<MyCampEditorSheet> createState() => _MyCampEditorSheetState();
}

class _MyCampEditorSheetState extends State<MyCampEditorSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _notesCtrl;
  late CampsiteType _type;
  late int _rating;
  String? _photoPath;
  File? _photoFile;

  MyCampDraft get _draft => widget.draft;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: _draft.name);
    _notesCtrl = TextEditingController(text: _draft.notes);
    _type = _draft.type;
    _rating = _draft.rating;
    _photoPath = _draft.photoPath;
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
    final savedName = await SavedPhotoStore.waypoints.importPhoto(
      picked.path,
      _draft.id,
    );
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

  MyCampDraft _currentDraft() => MyCampDraft(
    existing: _draft.existing,
    id: _draft.id,
    name: _nameCtrl.text,
    notes: _notesCtrl.text,
    type: _type,
    rating: _rating,
    photoPath: _photoPath,
    lat: _draft.lat,
    lon: _draft.lon,
    createdAt: _draft.createdAt,
  );

  void _save() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    final d = _currentDraft();
    final camp = Campsite(
      id: d.id,
      source: CampsiteSource.myCamp,
      name: name,
      type: d.type,
      fee: CampsiteFee.free,
      lat: d.lat,
      lon: d.lon,
      agency: 'My Camp',
      notes: d.notes.trim().isEmpty ? null : d.notes.trim(),
      rating: d.rating > 0 ? d.rating : null,
      photoPath: d.photoPath,
      createdAt: d.createdAt ?? DateTime.now(),
    );
    Navigator.of(context).pop(MyCampEditorResult.saved(camp, d));
  }

  void _changeLocation() {
    Navigator.of(
      context,
    ).pop(MyCampEditorResult.changeLocation(_currentDraft()));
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
              _draft.isNew ? 'Add My Camp' : 'Edit My Camp',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              key: const Key('my-camp-location'),
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white24),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.place,
                    color: Colors.cyanAccent,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Location',
                          style: TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                        Text(
                          MyCampPickBanner.formatCoords(_draft.lat, _draft.lon),
                          key: const Key('my-camp-location-coords'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.allowChangeLocation)
                    TextButton.icon(
                      key: const Key('my-camp-change-location'),
                      onPressed: _changeLocation,
                      icon: const Icon(Icons.edit_location_alt, size: 18),
                      label: const Text('Change location'),
                    ),
                ],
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
                  onSelected: (_) => setState(() => _type = CampsiteType.developed),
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
            if (_draft.existing != null)
              SizedBox(
                width: double.infinity,
                child: TextButton.icon(
                  key: const Key('share-item-my_camps'),
                  onPressed: () => openShareItems(
                    context,
                    ShareSelection.of('my_camps', [_draft.existing!.id]),
                  ),
                  icon: const Icon(Icons.share_outlined, size: 18),
                  label: const Text('Share saved camp'),
                ),
              ),
            if (widget.showCancel)
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  key: const Key('cancel-my-camp-btn'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// New id for a My Camp (same scheme as before: `my_` + a UUID).
String newMyCampId() => 'my_${const Uuid().v4()}';
