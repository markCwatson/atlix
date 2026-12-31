import 'package:flutter/material.dart';

import '../../models/poi.dart';
import '../../models/waypoint_colors.dart';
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

  /// Stand wind status, good winds, and hunt forecast card for stand/blind pins.
  final Widget? standWindSection;

  /// Sun/moon + Truck/Camp + Share Trip Plan section, if any.
  final Widget? backcountrySection;

  final VoidCallback? onPhotoTap;

  /// Opens photo [index] fullscreen (multi-photo strip); falls back to
  /// [onPhotoTap] when null.
  final void Function(int index)? onPhotoTapAt;
  final VoidCallback onEdit;
  final VoidCallback onMove;
  final VoidCallback onEditNotes;
  final VoidCallback onChangePhoto;
  final VoidCallback onDirections;
  final void Function(BuildContext anchor) onShare;
  final VoidCallback onDelete;

  /// Optional folder name & colour to display as a badge.
  final String? folderName;
  final Color? folderColor;

  /// Walk-in route action (follow saved walk-in route or plan a new one).
  final VoidCallback? onWalkInRoute;

  /// Name of an already-saved walk-in route linked to this waypoint, if any.
  final String? savedWalkInRouteName;

  /// Plan a brand-new walk-in route when one already exists.
  final VoidCallback? onPlanNewWalkInRoute;

  /// Link this non-stand waypoint to one or more hunting spots.
  final VoidCallback? onLinkToHuntingSpot;

  /// Names of hunting spots this waypoint is currently linked to.
  final List<String> linkedSpotNames;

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
    this.standWindSection,
    this.backcountrySection,
    this.onPhotoTap,
    this.onPhotoTapAt,
    this.folderName,
    this.folderColor,
    this.onWalkInRoute,
    this.savedWalkInRouteName,
    this.onPlanNewWalkInRoute,
    this.onLinkToHuntingSpot,
    this.linkedSpotNames = const [],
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
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: poi.color,
              border: WaypointColors.isLight(poi.color)
                  ? Border.all(color: Colors.white54)
                  : null,
            ),
            child: WaypointGlyph(
              type: poi.waypointType,
              size: 26,
              color: WaypointColors.glyphOn(poi.color),
            ),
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
    final photos = poi.photoPaths;
    final photoPath = poi.photoPath;
    final note = poi.note;
    void tap(int i) =>
        onPhotoTapAt != null ? onPhotoTapAt!(i) : onPhotoTap?.call();
    return [
      if (photos.length == 1) ...[
        const SizedBox(height: 4),
        PoiPhotoThumbnail(photoPath: photos.first, onTap: () => tap(0)),
      ] else if (photos.length > 1) ...[
        const SizedBox(height: 4),
        SizedBox(
          key: const ValueKey('poi-photo-strip'),
          height: 160,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: photos.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) => SizedBox(
              width: 160,
              child: PoiPhotoThumbnail(
                key: ValueKey('poi-photo-$i'),
                photoPath: photos[i],
                height: 160,
                onTap: () => tap(i),
              ),
            ),
          ),
        ),
      ],
      if ((folderName != null && folderName!.isNotEmpty) ||
          poi.tags.isNotEmpty) ...[
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (folderName != null && folderName!.isNotEmpty)
              Container(
                key: const ValueKey('waypoint-detail-folder'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: (folderColor ?? kWaypointAccent).withValues(
                    alpha: 0.2,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: (folderColor ?? kWaypointAccent).withValues(
                      alpha: 0.6,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.folder_outlined,
                      size: 14,
                      color: folderColor ?? kWaypointAccent,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      folderName!,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            for (final tag in poi.tags)
              Container(
                key: ValueKey('waypoint-detail-tag-$tag'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Colors.grey[800],
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '#$tag',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
          ],
        ),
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
      if (standWindSection != null) ...[
        const SizedBox(height: 16),
        standWindSection!,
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
        label: photoPath != null ? 'Add Another Photo' : 'Add Photo',
        color: Colors.lightBlue,
        onTap: onChangePhoto,
      ),
      const SizedBox(height: 8),
      if (onWalkInRoute != null) ...[
        _actionButton(
          key: const ValueKey('waypoint-walk-in-btn'),
          icon: Icons.hiking,
          label: savedWalkInRouteName != null
              ? 'Follow Walk-In Route'
              : 'Plan Walk-In Route',
          color: Colors.deepOrangeAccent,
          onTap: onWalkInRoute!,
        ),
        const SizedBox(height: 10),
        if (savedWalkInRouteName != null && onPlanNewWalkInRoute != null) ...[
          _actionButton(
            key: const ValueKey('waypoint-plan-new-walk-in-btn'),
            icon: Icons.edit_road,
            label: 'Plan New Walk-In Route',
            color: Colors.amberAccent,
            onTap: onPlanNewWalkInRoute!,
          ),
          const SizedBox(height: 10),
        ],
      ],
      if (onLinkToHuntingSpot != null) ...[
        _actionButton(
          key: const ValueKey('waypoint-link-hunting-spot-btn'),
          icon: Icons.forest_outlined,
          label: linkedSpotNames.isEmpty
              ? 'Link to Hunting Spot'
              : 'Linked Spots: ${linkedSpotNames.join(', ')}',
          color: Colors.amberAccent,
          onTap: onLinkToHuntingSpot!,
        ),
        const SizedBox(height: 8),
      ],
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
    Key? key,
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      key: key,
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
