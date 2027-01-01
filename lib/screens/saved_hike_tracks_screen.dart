import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../blocs/gpx_route_cubit.dart';
import '../blocs/hike_track_cubit.dart';
import '../blocs/shown_hike_cubit.dart';
import '../blocs/units_cubit.dart';
import '../models/hike_track.dart';
import '../services/gpx/gpx_files.dart';
import '../services/gpx/kmz_export.dart';
import '../services/hike_calorie_calculator.dart';
import '../services/trail_pack_service.dart';
import '../widgets/app_notification.dart';
import '../widgets/share_selection.dart';
import 'hike_summary_screen.dart';
import 'share_items_screen.dart';

/// Shows a list of saved hike tracks.
class SavedHikeTracksScreen extends StatefulWidget {
  const SavedHikeTracksScreen({super.key});

  @override
  State<SavedHikeTracksScreen> createState() => _SavedHikeTracksScreenState();
}

class _SavedHikeTracksScreenState extends State<SavedHikeTracksScreen>
    with ShareSelectionState {
  @override
  String get shareDomain => 'hikes';

  List<HikeTrack>? _tracks;
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _loaded = true;
      _load();
    }
  }

  Future<void> _load() async {
    final tracks = await context.read<HikeTrackCubit>().loadSaved();
    if (mounted) setState(() => _tracks = tracks);
  }

  @override
  Widget build(BuildContext context) {
    final shownId = context.watch<ShownHikeCubit>().state.track?.id;
    return Scaffold(
      backgroundColor: Colors.grey[900],
      appBar: selection.active
          ? ShareSelectionAppBar(
              controller: selection,
              all: [for (final t in _tracks ?? const <HikeTrack>[]) t.id],
            )
          : AppBar(
              title: const Text('Saved Hikes'),
              backgroundColor: Colors.grey[850],
              foregroundColor: Colors.white,
              actions: [
                if (_tracks != null && _tracks!.isNotEmpty)
                  ShareSelectButton(selection),
                if (_tracks != null && _tracks!.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.delete_sweep),
                    tooltip: 'Delete All',
                    onPressed: _deleteAll,
                  ),
              ],
            ),
      body: _tracks == null
          ? const Center(
              child: CircularProgressIndicator(color: Colors.orangeAccent),
            )
          : _tracks!.isEmpty
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.directions_walk, color: Colors.white24, size: 64),
                  SizedBox(height: 12),
                  Text(
                    'No saved hikes yet',
                    style: TextStyle(color: Colors.white54, fontSize: 16),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Start a hike and tap Save to keep it here',
                    style: TextStyle(color: Colors.white38, fontSize: 13),
                  ),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: _tracks!.length,
              itemBuilder: (context, index) => ShareSelectable(
                controller: selection,
                id: _tracks![index].id,
                child: _HikeTile(
                  track: _tracks![index],
                  shown: _tracks![index].id == shownId,
                  onTap: () => _viewTrack(_tracks![index]),
                  onToggleMap: () => _toggleOnMap(_tracks![index]),
                  onFollowAsTrail: () =>
                      _followAsPersonalTrail(_tracks![index]),
                  onDelete: () => _delete(_tracks![index]),
                ),
              ),
            ),
    );
  }

  Future<void> _deleteAll() async {
    final count = _tracks?.length ?? 0;
    if (count == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.grey[850],
        title: const Text('Delete All?', style: TextStyle(color: Colors.white)),
        content: Text(
          'This will permanently remove all $count saved hikes.',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Delete All',
              style: TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final shown = context.read<ShownHikeCubit>();
      for (final t in List<HikeTrack>.from(_tracks!)) {
        await context.read<HikeTrackCubit>().deleteSaved(t.id);
        shown.removeIfDeleted(t.id);
      }
      _load();
    }
  }

  /// Open the saved hike's page (map, stats, Show on Main Map).
  Future<void> _viewTrack(HikeTrack track) async {
    final hikes = context.read<HikeTrackCubit>();
    final shown = context.read<ShownHikeCubit>();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => HikeSummaryScreen(
          track: track,
          viewOnly: true,
          onRename: (name) async {
            final updated = await hikes.renameSaved(track.id, name);
            if (updated != null) shown.refresh(updated);
          },
          onRecalculateCalories: (profile) async {
            final updated = await hikes.recalculateSaved(track.id, profile);
            if (updated != null) shown.refresh(updated);
            return updated;
          },
        ),
      ),
    );
    if (mounted) _load(); // a rename may have changed the list
  }

  /// Convert a saved hike into a followable Personal Trail in GpxRouteCubit.
  Future<void> _followAsPersonalTrail(HikeTrack track) async {
    GpxRouteCubit? gpx;
    try {
      gpx = context.read<GpxRouteCubit>();
    } catch (_) {
      return;
    }
    final route = hikeTrackToPersonalTrail(track);
    await gpx.saveRoute(route, activate: true);
    if (!mounted) return;
    AppNotification.success(
      context,
      'Following "${track.name}" as personal trail',
    );
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  /// One-tap map pin: put the hike on the main map, or take it off.
  void _toggleOnMap(HikeTrack track) {
    final shown = context.read<ShownHikeCubit>();
    if (shown.isShown(track.id)) {
      shown.hide();
      AppNotification.success(context, 'Hike removed from map');
    } else {
      shown.show(track);
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  Future<void> _delete(HikeTrack track) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.grey[850],
        title: const Text(
          'Delete Hike?',
          style: TextStyle(color: Colors.white),
        ),
        content: const Text(
          'This will permanently remove the saved hike track.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await context.read<HikeTrackCubit>().deleteSaved(track.id);
      if (mounted) context.read<ShownHikeCubit>().removeIfDeleted(track.id);
      _load();
    }
  }
}

class _HikeTile extends StatelessWidget {
  final HikeTrack track;
  final bool shown;
  final VoidCallback onTap;
  final VoidCallback onToggleMap;
  final VoidCallback onFollowAsTrail;
  final VoidCallback onDelete;

  const _HikeTile({
    required this.track,
    required this.shown,
    required this.onTap,
    required this.onToggleMap,
    required this.onFollowAsTrail,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final units = context.units;
    final distance = units.distance(track.totalDistanceMeters);
    final elev =
        '↑${units.elevation(track.elevationGainMeters)}  '
        '↓${units.elevation(track.elevationLossMeters)}';
    final time = _formatTime(track.startTime);

    return ListTile(
      key: ValueKey('saved-hike-${track.id}'),
      tileColor: shown ? Colors.teal.withAlpha(36) : null,
      leading: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: Colors.teal.withAlpha(40),
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Icon(Icons.directions_walk, color: Colors.teal, size: 24),
      ),
      title: Text(
        track.name,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w500,
        ),
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        track.caloriesKcal != null
            ? '$distance  •  ${track.formattedDuration}  •  ${HikeCalorieCalculator.formatKcal(track.caloriesKcal)}\n$elev  •  $time'
            : '$distance  •  ${track.formattedDuration}  •  $elev\n$time',
        style: const TextStyle(color: Colors.white54, fontSize: 12),
      ),
      isThreeLine: true,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: ValueKey('saved-hike-trail-${track.id}'),
            tooltip: 'Follow as personal trail',
            icon: const Icon(Icons.route, color: Colors.white54),
            onPressed: onFollowAsTrail,
          ),
          IconButton(
            key: ValueKey('saved-hike-map-${track.id}'),
            tooltip: shown ? 'Remove from map' : 'Show on main map',
            icon: Icon(
              shown ? Icons.place : Icons.place_outlined,
              color: shown ? Colors.tealAccent : Colors.white38,
            ),
            onPressed: onToggleMap,
          ),
          ShareItemButton(
            domain: 'hikes',
            id: track.id,
            buttonKey: ValueKey('saved-hike-share-${track.id}'),
            tooltip: 'Share hike',
            color: Colors.white38,
            alternative: ShareAlternative(
              key: 'hike-share-gpx',
              label: 'Export GPX',
              description: 'A GPX track for other mapping apps',
              icon: Icons.route,
              onShare: (anchor) => GpxFiles.shareHike(anchor, track),
            ),
            moreAlternatives: [
              ShareAlternative(
                key: 'hike-share-kmz',
                label: 'Export KMZ (Google Earth)',
                description: 'A KMZ track that opens in Google Earth',
                icon: Icons.public,
                onShare: (anchor) async {
                  final bytes = await KmzExport.build(
                    name: track.name,
                    tracks: [KmzExport.hike(track)],
                  );
                  if (anchor.mounted) {
                    await KmzExport.share(anchor, track.name, bytes);
                  }
                },
              ),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Colors.white38),
            onPressed: onDelete,
          ),
        ],
      ),
      onTap: onTap,
    );
  }

  String _formatTime(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${dt.month}/${dt.day}/${dt.year}';
  }
}
