import 'package:flutter/material.dart';

import '../../blocs/units_cubit.dart';
import '../../services/measure_controller.dart';
import '../../services/measure_math.dart';
import '../../services/units.dart';
import '../gpx/elevation_profile_chart.dart';

/// Plan Route panel: live distance, elevation gain/loss and profile, with
/// Undo / Clear / Reverse / Out & Back / Save. Tap a vertex on the map to
/// select it, then tap elsewhere to move it or use Delete point.
class RouteBuilderPanel extends StatelessWidget {
  final MeasureController controller;
  final VoidCallback onSave;
  final VoidCallback onClose;
  final VoidCallback? onAutoPlan;
  final bool autoPlanLoading;

  const RouteBuilderPanel({
    super.key,
    required this.controller,
    required this.onSave,
    required this.onClose,
    this.onAutoPlan,
    this.autoPlanLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    final units = context.units;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        final count = c.points.length;
        final sel = c.selectedIndex;
        final picking = c.isSelectingPoint;
        return Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 6),
          decoration: BoxDecoration(
            color: Colors.black87,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.edit_road,
                    color: Colors.amberAccent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      c.targetPoiName != null
                          ? 'Walk-in · ${c.targetPoiName}'
                          : c.tripName != null
                          ? 'Plan route · ${c.tripName}'
                          : 'Plan route',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  _btn(
                    'route-undo',
                    Icons.undo,
                    'Undo last point',
                    c.canUndo ? c.undo : null,
                  ),
                  _btn(
                    'route-clear',
                    Icons.delete_sweep,
                    'Clear',
                    c.canUndo ? c.clear : null,
                  ),
                  _btn('route-close', Icons.close, 'Close Plan Route', onClose),
                ],
              ),
              _readout(count, sel, picking, units),
              if (count >= 2) ...[
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ElevationProfileChart(profile: c.profile, height: 56),
                ),
              ],
              const SizedBox(height: 2),
              Wrap(
                spacing: 4,
                children: [
                  if (c.targetPoiId != null && onAutoPlan != null)
                    _chip(
                      'route-auto-plan',
                      Icons.alt_route,
                      autoPlanLoading ? 'Planning…' : 'Auto route',
                      autoPlanLoading ? null : onAutoPlan,
                      color: Colors.lightBlueAccent,
                    ),
                  if (count > 0)
                    _chip(
                      'route-edit-point',
                      sel != null || picking ? Icons.close : Icons.open_with,
                      sel != null || picking ? 'Done' : 'Edit point',
                      c.toggleSelectingPoint,
                      color: sel != null || picking ? Colors.amberAccent : Colors.white,
                    ),
                  if (sel != null)
                    _chip(
                      'route-delete-point',
                      Icons.remove_circle_outline,
                      'Delete point',
                      () => c.removePoint(sel),
                    ),
                  _chip(
                    'route-reverse',
                    Icons.swap_horiz,
                    'Reverse',
                    count >= 2 ? c.reverse : null,
                  ),
                  _chip(
                    'route-out-back',
                    Icons.u_turn_left,
                    'Out & Back',
                    count >= 2 ? c.outAndBack : null,
                  ),
                  _chip(
                    'route-save',
                    Icons.save_alt,
                    'Save route',
                    c.canSave ? onSave : null,
                    color: Colors.amberAccent,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _readout(int count, int? sel, bool picking, Units units) {
    const secondary = TextStyle(color: Colors.white70, fontSize: 12);
    if (sel != null) {
      return Text(
        'Point ${sel + 1} selected · drag it or tap the map to move it',
        style: const TextStyle(color: Colors.amberAccent, fontSize: 12),
      );
    }
    if (picking) {
      return const Text(
        'Tap a point on the map to select it',
        style: TextStyle(color: Colors.amberAccent, fontSize: 12),
      );
    }
    if (count < 2) {
      final isWalkIn = controller.targetPoiName != null;
      return Text(
        count == 0
            ? (isWalkIn
                  ? 'Tap the map to place your starting point, or use Auto route'
                  : 'Tap the map to add route points')
            : (isWalkIn
                  ? 'Tap the next point, or tap Auto route from this point'
                  : 'Tap the next point · long-press a point to move it'),
        style: secondary,
      );
    }
    final change = controller.elevationChange;
    final elev = switch (controller.elevationStatus) {
      MeasureElevationStatus.ready =>
        '↑ ${units.elevation(change!.gainMeters)}  ↓ ${units.elevation(change.lossMeters)}',
      MeasureElevationStatus.loading => 'Elevation loading…',
      MeasureElevationStatus.unavailable => 'Elevation unavailable offline',
      MeasureElevationStatus.none => '',
    };
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: units.distance(controller.totalMeters, precise: true),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          TextSpan(text: '  ·  $count pts  ·  $elev', style: secondary),
        ],
      ),
      key: const ValueKey('route-readout'),
    );
  }

  static String bearingLabel(MeasurePoint a, MeasurePoint b) =>
      MeasureMath.formatBearing(MeasureMath.bearingDegrees(a, b));

  Widget _btn(String key, IconData icon, String tip, VoidCallback? onTap) =>
      IconButton(
        key: ValueKey(key),
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        onPressed: onTap,
        icon: Icon(icon, color: Colors.white, size: 20),
      );

  Widget _chip(
    String key,
    IconData icon,
    String label,
    VoidCallback? onTap, {
    Color color = Colors.white,
  }) => TextButton.icon(
    key: ValueKey(key),
    style: TextButton.styleFrom(
      foregroundColor: color,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8),
    ),
    onPressed: onTap,
    icon: Icon(icon, size: 18),
    label: Text(label, style: const TextStyle(fontSize: 12)),
  );
}

/// Asks for the planned route's name; null when cancelled.
Future<String?> showRouteNameDialog(BuildContext context, String initial) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: Colors.grey[850],
      title: const Text('Save Route', style: TextStyle(color: Colors.white)),
      content: TextField(
        key: const ValueKey('route-name'),
        controller: controller,
        autofocus: true,
        style: const TextStyle(color: Colors.white),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
        ),
        TextButton(
          key: const ValueKey('route-name-save'),
          onPressed: () => Navigator.pop(ctx, controller.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
}
