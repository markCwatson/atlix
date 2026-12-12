import 'package:flutter/material.dart';

import '../../models/poi.dart';
import '../../widgets/poi_photo_thumbnail.dart';
import 'waypoint_editor_sheet.dart' show WaypointGlyph;
import 'waypoint_pin_renderer.dart' show kWaypointAccent;

/// Largest share of the screen height the waypoint detail sheet may use.
/// The rest stays as dimmed map scrim so tap-outside always dismisses it.
const double kWaypointSheetMaxHeightFraction = 0.85;

/// Opens a waypoint detail sheet with the app's dark rounded styling.
///
/// [useSafeArea] keeps the sheet clear of the status bar / notch, and the
/// sheet itself caps its height (see [WaypointDetailSheet]) so swipe-down,
/// tap-outside and the close button all lead back to the map.
Future<T?> showWaypointDetailSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.grey[900],
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: true,
    enableDrag: true,
    builder: builder,
  );
}

/// Detail sheet for a saved waypoint: a pinned header (glyph, title,
/// category, coordinates, time, close button) above a scrollable body
/// (photo, notes, backcountry extras and every action button).
///
/// Plain widget driven by callbacks so the map screen only wires actions
/// and the layout can be widget-tested without Mapbox.
class WaypointDetailSheet extends StatelessWidget {
  final Poi poi;
  final String timestampLabel;

  /// Sun/moon + Truck/Camp + Share Trip Plan section, if any.
  final Widget? backcountrySection;

  final VoidCallback? onPhotoTap;
  final VoidCallback onEdit;
  final VoidCallback onMove;
  final VoidCallback onEditNotes;
  final VoidCallback onChangePhoto;
  final VoidCallback onDirections;
  final void Function(BuildContext anchor) onShare;
  final VoidCallback onDelete;

  /// Defaults to popping the sheet.
  final VoidCallback? onClose;

  const WaypointDetailSheet({
    super.key,
    required this.poi,
    required this.timestampLabel,
    required this.onEdit,
    required this.onMove,
    required this.onEditNotes,
    required this.onChangePhoto,
    required this.onDirections,
    required this.onShare,
    required this.onDelete,
    this.backcountrySection,
    this.onPhotoTap,
    this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final maxHeight =
        MediaQuery.sizeOf(context).height * kWaypointSheetMaxHeightFraction;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return ConstrainedBox(
      key: const ValueKey('waypoint-detail-sheet'),
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _dragHandle(),
          _header(context),
          Flexible(
            child: SingleChildScrollView(
              key: const ValueKey('waypoint-sheet-body'),
              padding: EdgeInsets.fromLTRB(24, 12, 24, 24 + bottomInset),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _body(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _dragHandle() {
    return Center(
      child: Container(
        key: const ValueKey('waypoint-sheet-handle'),
        margin: const EdgeInsets.only(top: 10, bottom: 4),
        width: 40,
        height: 4,
        decoration: BoxDecoration(
          color: Colors.white24,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 8, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: kWaypointAccent,
            ),
            child: WaypointGlyph(type: poi.waypointType, size: 26),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  poi.displayName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (poi.displayName != poi.waypointType.label)
                  Text(
                    poi.waypointType.label,
                    style: const TextStyle(color: Colors.white54, fontSize: 14),
                  ),
                const SizedBox(height: 4),
                Text(
                  '${poi.latitude.toStringAsFixed(5)}, '
                  '${poi.longitude.toStringAsFixed(5)}',
                  style: const TextStyle(color: Colors.white54, fontSize: 13),
                ),
                const SizedBox(height: 2),
                Text(
                  timestampLabel,
                  style: const TextStyle(color: Colors.white38, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(
            key: const ValueKey('waypoint-sheet-close'),
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            color: Colors.white70,
            iconSize: 26,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: onClose ?? () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }

  List<Widget> _body() {
    final photoPath = poi.photoPath;
    final note = poi.note;
    return [
      if (photoPath != null) ...[
        const SizedBox(height: 4),
        PoiPhotoThumbnail(photoPath: photoPath, onTap: onPhotoTap ?? () {}),
      ],
      if (note != null && note.isNotEmpty) ...[
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.grey[800],
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            note,
            style: const TextStyle(color: Colors.white, fontSize: 15),
          ),
        ),
      ],
      if (backcountrySection != null) ...[
        const SizedBox(height: 16),
        backcountrySection!,
      ],
      const SizedBox(height: 20),
      _actionButton(
        icon: Icons.edit_location_alt,
        label: 'Edit Waypoint',
        color: kWaypointAccent,
        onTap: onEdit,
      ),
      const SizedBox(height: 8),
      _actionButton(
        icon: Icons.open_with,
        label: 'Move Waypoint',
        color: Colors.amber,
        onTap: onMove,
      ),
      const SizedBox(height: 8),
      _actionButton(
        icon: Icons.edit,
        label: note != null ? 'Edit Notes' : 'Add Notes',
        color: Colors.orangeAccent,
        onTap: onEditNotes,
      ),
      const SizedBox(height: 8),
      _actionButton(
        icon: Icons.camera_alt,
        label: photoPath != null ? 'Change Photo' : 'Add Photo',
        color: Colors.lightBlue,
        onTap: onChangePhoto,
      ),
      const SizedBox(height: 8),
      _actionButton(
        icon: Icons.directions,
        label: 'Get Directions',
        color: Colors.green,
        onTap: onDirections,
      ),
      const SizedBox(height: 8),
      Builder(
        builder: (anchor) => _actionButton(
          icon: Icons.ios_share,
          label: 'Share Waypoint',
          color: Colors.tealAccent,
          onTap: () => onShare(anchor),
        ),
      ),
      const SizedBox(height: 8),
      _actionButton(
        icon: Icons.delete,
        label: 'Delete Pin',
        color: Colors.red,
        onTap: onDelete,
      ),
    ];
  }

  Widget _actionButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: color.withValues(alpha: 0.15),
          foregroundColor: color,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: color.withValues(alpha: 0.3)),
          ),
        ),
        icon: Icon(icon, size: 20),
        label: Text(label),
        onPressed: onTap,
      ),
    );
  }
}
