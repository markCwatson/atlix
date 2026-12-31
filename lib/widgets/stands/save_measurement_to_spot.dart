import 'package:flutter/material.dart';

import '../../blocs/units_cubit.dart';
import '../../models/hunting_spot.dart';
import '../../services/hunting_spot_service.dart';
import '../../services/measure_controller.dart';
import '../app_notification.dart';
import 'hunting_spot_pickers.dart';

/// Lets the user pick a hunting spot and label, then saves the current
/// measurement to that spot.
Future<void> saveMeasurementToHuntingSpot(
  BuildContext context,
  MeasureController m,
) async {
  if (!m.canSave) return;
  final spot = await showHuntingSpotPickerSheet(
    context,
    title: 'Save Measurement to Hunting Spot',
    subtitle: 'Attach this distance line so it shows with the spot.',
  );
  if (!context.mounted || spot == null) return;
  final units = context.readUnits;
  final defaultLabel = '${units.distance(m.totalMeters)} measurement';
  final label = await showSaveToSpotLabelDialog(
    context,
    title: 'Save Measurement',
    defaultLabel: defaultLabel,
  );
  if (!context.mounted || label == null) return;
  final pts = m.points;
  final elevs = m.elevations;
  final measurement = SpotMeasurement(
    id: DateTime.now().microsecondsSinceEpoch.toString(),
    label: label,
    points: [
      for (var i = 0; i < pts.length; i++)
        SpotPoint(
          lat: pts[i].lat,
          lon: pts[i].lon,
          elevationMeters: i < elevs.length ? elevs[i] : null,
        ),
    ],
    totalMeters: m.totalMeters,
    bearingDeg: m.lastBearingDegrees,
    createdAt: DateTime.now(),
  );
  await HuntingSpotService.instance.addMeasurement(spot.id, measurement);
  if (!context.mounted) return;
  AppNotification.success(context, 'Saved "$label" to hunting spot');
}
