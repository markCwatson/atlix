import 'package:flutter/material.dart';

import '../../models/campsite.dart';
import '../../services/camping/camping_storage_service.dart';
import '../../services/camping/my_camp_pick_controller.dart';
import '../../services/saved_photo_store.dart';
import '../../widgets/camping/my_camp_pick_banner.dart';
import '../../widgets/share_selection.dart';
import 'my_camp_editor_sheet.dart';

/// Private user-saved campsites (My Camps) with name, notes, 1–5 star rating,
/// and optional local photo.
///
/// Adding a camp, or changing a camp's location, is done on the map: the
/// list asks [pickController] to start pick mode and closes, and the map
/// screen takes over (crosshair + "Use This Spot"), then opens the editor.
class MyCampsScreen extends StatefulWidget {
  /// Where a new camp's pick starts (the user's location or the map centre).
  final double defaultLat;
  final double defaultLon;
  final CampingStorageService? storage;
  final ValueChanged<Campsite>? onShowOnMap;
  final VoidCallback? onChanged;
  final MyCampPickController? pickController;

  const MyCampsScreen({
    super.key,
    required this.defaultLat,
    required this.defaultLon,
    this.storage,
    this.onShowOnMap,
    this.onChanged,
    this.pickController,
  });

  @override
  State<MyCampsScreen> createState() => _MyCampsScreenState();
}

class _MyCampsScreenState extends State<MyCampsScreen>
    with ShareSelectionState {
  @override
  String get shareDomain => 'my_camps';

  CampingStorageService get _storage =>
      widget.storage ?? CampingStorageService.instance;
  MyCampPickController get _pick =>
      widget.pickController ?? MyCampPickController.instance;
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

  /// Leaves the list and asks the map to pick a spot.
  void _startPick(MyCampPickRequest request) {
    _pick.begin(request);
    Navigator.of(context).pop();
  }

  /// Add Camp: pick the spot on the map first.
  void _addCamp() {
    _startPick(
      MyCampPickRequest(
        draft: null,
        startLat: widget.defaultLat,
        startLon: widget.defaultLon,
        returnToList: true,
      ),
    );
  }

  Future<void> _openEditor(Campsite existing) async {
    final result = await showMyCampEditor(
      context,
      MyCampDraft.fromCamp(existing),
    );
    if (result == null || !mounted) return;
    if (result.changeLocation) {
      final d = result.draft;
      _startPick(
        MyCampPickRequest(
          draft: d,
          startLat: d.lat,
          startLon: d.lon,
          returnToList: true,
        ),
      );
      return;
    }
    final camp = result.camp;
    if (camp == null) return;
    await _storage.saveMyCamp(camp);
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
      appBar: selection.active
          ? ShareSelectionAppBar(
              controller: selection,
              all: [for (final c in _camps) c.id],
            )
          : AppBar(
              title: const Text('My Camps'),
              actions: [if (_camps.isNotEmpty) ShareSelectButton(selection)],
            ),
      floatingActionButton: selection.active
          ? null
          : FloatingActionButton.extended(
              key: const Key('add-my-camp-btn'),
              onPressed: _addCamp,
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
                  'Save your own private camp spots with notes, a rating, and a photo. Tap Add Camp, then move the map to your camp spot. They stay on your device and work offline.',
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
                return ShareSelectable(
                  controller: selection,
                  id: c.id,
                  child: ListTile(
                    key: Key('my-camp-${c.id}'),
                    leading: const Icon(
                      Icons.push_pin,
                      color: Colors.cyanAccent,
                    ),
                    title: Text(c.name),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          MyCampPickBanner.formatCoords(c.lat, c.lon),
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white54,
                          ),
                        ),
                        if (c.rating != null && c.rating! > 0)
                          Row(
                            children: List.generate(
                              5,
                              (idx) => Icon(
                                idx < c.rating!
                                    ? Icons.star
                                    : Icons.star_border,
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
                          tooltip: 'Edit',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () => _openEditor(c),
                        ),
                        IconButton(
                          tooltip: 'Delete',
                          icon: const Icon(
                            Icons.delete_outline,
                            color: Colors.redAccent,
                          ),
                          onPressed: () => _delete(c),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
