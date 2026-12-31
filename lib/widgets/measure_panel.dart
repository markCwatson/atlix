import 'package:flutter/material.dart';

import '../blocs/units_cubit.dart';
import '../services/measure_controller.dart';
import '../services/measure_math.dart';
import '../services/units.dart';

/// Compact read-out for the map measurement tool: total distance, last
/// segment and bearing, elevation gain/loss, plus Undo / Clear / Done.
class MeasurePanel extends StatelessWidget {
  final MeasureController controller;
  final VoidCallback onClose;
  final VoidCallback? onSaveToSpot;

  const MeasurePanel({
    super.key,
    required this.controller,
    required this.onClose,
    this.onSaveToSpot,
  });

  @override
  Widget build(BuildContext context) {
    final units = context.units;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final count = controller.points.length;
        return Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          decoration: BoxDecoration(
            color: Colors.black87,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              const Icon(Icons.straighten, color: Colors.tealAccent, size: 20),
              const SizedBox(width: 10),
              Expanded(child: _readout(count, units)),
              if (onSaveToSpot != null && controller.canSave)
                IconButton(
                  key: const ValueKey('measure-save-to-spot'),
                  tooltip: 'Save to Hunting Spot',
                  visualDensity: VisualDensity.compact,
                  onPressed: onSaveToSpot,
                  icon: const Icon(
                    Icons.bookmark_add_outlined,
                    color: Colors.amberAccent,
                  ),
                ),
              IconButton(
                key: const ValueKey('measure-undo'),
                tooltip: 'Undo last point',
                visualDensity: VisualDensity.compact,
                onPressed: controller.canUndo ? controller.undo : null,
                icon: const Icon(Icons.undo, color: Colors.white),
              ),
              IconButton(
                key: const ValueKey('measure-clear'),
                tooltip: 'Clear',
                visualDensity: VisualDensity.compact,
                onPressed: controller.canUndo ? controller.clear : null,
                icon: const Icon(Icons.delete_sweep, color: Colors.white),
              ),
              IconButton(
                key: const ValueKey('measure-close'),
                tooltip: 'Done measuring',
                visualDensity: VisualDensity.compact,
                onPressed: onClose,
                icon: const Icon(Icons.close, color: Colors.white70),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _readout(int count, Units units) {
    const primary = TextStyle(
      color: Colors.white,
      fontSize: 15,
      fontWeight: FontWeight.w700,
    );
    const secondary = TextStyle(color: Colors.white70, fontSize: 12);
    if (count < 2) {
      return Text(
        count == 0 ? 'Tap the map to start measuring' : 'Tap another point',
        style: secondary,
      );
    }
    final segment = controller.lastSegmentMeters!;
    final bearingDeg = controller.lastBearingDegrees!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          units.distance(controller.totalMeters, precise: true),
          style: primary,
        ),
        Text(
          'Last ${units.distance(segment, precise: true)} · '
          '${MeasureMath.formatBearing(bearingDeg)}',
          style: secondary,
        ),
        Text(_elevationText(units), style: secondary),
      ],
    );
  }

  String _elevationText(Units units) {
    switch (controller.elevationStatus) {
      case MeasureElevationStatus.none:
        return '';
      case MeasureElevationStatus.loading:
        return 'Elevation loading…';
      case MeasureElevationStatus.unavailable:
        return 'Elevation unavailable offline';
      case MeasureElevationStatus.ready:
        final change = controller.elevationChange!;
        return '↑ ${units.elevation(change.gainMeters)}  '
            '↓ ${units.elevation(change.lossMeters)}';
    }
  }
}
