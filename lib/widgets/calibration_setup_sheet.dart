import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../ballistics/calibration_math.dart';
import '../ballistics/pattern_engine.dart';
import '../models/shotgun_setup.dart';

/// What the user chose in [CalibrationSetupSheet].
class CalibrationConfig {
  final ImageSource source;
  final double sheetSizeInches;
  final double distanceYards;
  const CalibrationConfig({
    required this.source,
    required this.sheetSizeInches,
    required this.distanceYards,
  });
}

/// Predicted fraction of [setup]'s load that lands on a square sheet.
double predictedOnSheetFraction(
  ShotgunSetup setup,
  double distanceYards,
  double sheetSizeInches,
) => CalibrationMath.fractionOnSquare(
  PatternEngine.modelSigmaInches(setup, distanceYards),
  Offset.zero,
  sheetSizeInches / 2,
);

/// Warning text when the model's pattern will badly overflow the sheet, or
/// null when the distance/sheet combination is fine.
String? overflowWarning(
  ShotgunSetup setup,
  double distanceYards,
  double sheetSizeInches,
) {
  final onSheet = predictedOnSheetFraction(
    setup,
    distanceYards,
    sheetSizeInches,
  );
  if (onSheet >= CalibrationMath.overflowWarnOnSheet) return null;
  var closer = distanceYards;
  while (closer > CalibrationMath.minDistanceYards &&
      predictedOnSheetFraction(setup, closer, sheetSizeInches) < 0.6) {
    closer -= 5;
  }
  closer = closer.clamp(
    CalibrationMath.minDistanceYards,
    CalibrationMath.maxDistanceYards,
  );
  final pct = (onSheet * 100).round();
  return 'Wide pattern: only ~$pct% of this load will land on a '
      '${sheetSizeInches.toStringAsFixed(0)}" sheet at '
      '${distanceYards.toStringAsFixed(0)} yds. Step closer '
      '(~${closer.toStringAsFixed(0)} yds) or use a larger sheet.';
}

/// Bottom sheet: instructions, sheet size and a choke-smart distance picker
/// (15–50 yds) with a wide-pattern warning.
class CalibrationSetupSheet extends StatefulWidget {
  final ShotgunSetup setup;
  const CalibrationSetupSheet({super.key, required this.setup});

  static const presets = <double>[15, 20, 25, 30, 35, 40, 50];

  static Future<CalibrationConfig?> show(
    BuildContext context,
    ShotgunSetup setup,
  ) => showModalBottomSheet<CalibrationConfig>(
    context: context,
    backgroundColor: Colors.grey[850],
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    isScrollControlled: true,
    builder: (_) => CalibrationSetupSheet(setup: setup),
  );

  @override
  State<CalibrationSetupSheet> createState() => _CalibrationSetupSheetState();
}

class _CalibrationSetupSheetState extends State<CalibrationSetupSheet> {
  final _sizeCtrl = TextEditingController(text: '24');
  late double _distance;

  @override
  void initState() {
    super.initState();
    _distance = CalibrationMath.recommendedDistanceYards(widget.setup);
  }

  @override
  void dispose() {
    _sizeCtrl.dispose();
    super.dispose();
  }

  double get _sheet {
    final v = double.tryParse(_sizeCtrl.text);
    return (v == null || v <= 0) ? 24.0 : v;
  }

  void _setDistance(double d) => setState(
    () => _distance = d.clamp(
      CalibrationMath.minDistanceYards,
      CalibrationMath.maxDistanceYards,
    ),
  );

  void _pop(ImageSource source) {
    final size = double.tryParse(_sizeCtrl.text);
    if (size == null || size <= 0) return;
    Navigator.of(context).pop(
      CalibrationConfig(
        source: source,
        sheetSizeInches: size,
        distanceYards: _distance,
      ),
    );
  }

  void _showInstructions() {
    showDialog(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.grey[900],
        insetPadding: const EdgeInsets.all(16),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: InteractiveViewer(
            child: Image.asset(
              'assets/images/instructions.jpg',
              fit: BoxFit.contain,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rec = CalibrationMath.recommendedDistanceYards(widget.setup);
    final warning = overflowWarning(widget.setup, _distance, _sheet);
    final chokeLabel = widget.setup.shotSize.isBuckshot
        ? 'buckshot'
        : widget.setup.chokeType.label;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Center(
              child: Text(
                'Calibration Setup',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(height: 12),
            GestureDetector(
              onTap: _showInstructions,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.asset(
                  'assets/images/instructions.jpg',
                  height: 140,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox(height: 0),
                ),
              ),
            ),
            const SizedBox(height: 6),
            const Center(
              child: Text(
                'Tap image for full instructions',
                style: TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Shoot at your recommended distance: '
              '${rec.toStringAsFixed(0)} yds for $chokeLabel '
              '(25–40 yds by choke).',
              key: const Key('calibration-recommended'),
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Text(
                  'Distance',
                  style: TextStyle(color: Colors.white54, fontSize: 13),
                ),
                const Spacer(),
                IconButton(
                  key: const Key('calibration-distance-minus'),
                  icon: const Icon(Icons.remove, color: Colors.white70),
                  onPressed: () => _setDistance(_distance - 1),
                ),
                Text(
                  '${_distance.toStringAsFixed(0)} yds',
                  key: const Key('calibration-distance'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                IconButton(
                  key: const Key('calibration-distance-plus'),
                  icon: const Icon(Icons.add, color: Colors.white70),
                  onPressed: () => _setDistance(_distance + 1),
                ),
              ],
            ),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final p in CalibrationSetupSheet.presets)
                  ChoiceChip(
                    label: Text(
                      p == rec
                          ? '${p.toStringAsFixed(0)}★'
                          : p.toStringAsFixed(0),
                    ),
                    selected: _distance == p,
                    selectedColor: Colors.orangeAccent,
                    onSelected: (_) => _setDistance(p),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _sizeCtrl,
              onChanged: (_) => setState(() {}),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'Square target size (inches)',
                labelStyle: TextStyle(color: Colors.white54, fontSize: 13),
                enabledBorder: UnderlineInputBorder(
                  borderSide: BorderSide(color: Colors.white24),
                ),
                focusedBorder: UnderlineInputBorder(
                  borderSide: BorderSide(color: Colors.orangeAccent),
                ),
              ),
            ),
            if (warning != null) ...[
              const SizedBox(height: 10),
              Container(
                key: const Key('calibration-overflow-warning'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Colors.orange.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber,
                      color: Colors.orange,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        warning,
                        style: const TextStyle(
                          color: Colors.orange,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),
            const Text(
              'Aim at the centre of the sheet. Any target colour works; '
              'pellets that miss the paper are accounted for.',
              style: TextStyle(color: Colors.white38, fontSize: 12),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.photo_library, size: 18),
                    label: const Text('Photos'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white70,
                      side: const BorderSide(color: Colors.white24),
                    ),
                    onPressed: () => _pop(ImageSource.gallery),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.camera_alt, size: 18),
                    label: const Text('Take Photo'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.orangeAccent,
                      foregroundColor: Colors.black,
                    ),
                    onPressed: () => _pop(ImageSource.camera),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
