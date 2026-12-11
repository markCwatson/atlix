import 'package:flutter/material.dart';

import '../services/plant_safety_service.dart';

/// Compact caution strip shown on plant ID results when a candidate is on
/// the offline hazard list. Never states that a plant is safe.
class PlantCautionBanner extends StatelessWidget {
  final PlantHazardMatch match;

  /// True when the match is the prediction the user is looking at; false
  /// when it is another of the top candidates.
  final bool isSelected;

  const PlantCautionBanner({
    super.key,
    required this.match,
    this.isSelected = true,
  });

  static Color colorFor(PlantHazardSeverity s) => switch (s) {
    PlantHazardSeverity.deadly => Colors.redAccent,
    PlantHazardSeverity.toxic => Colors.deepOrangeAccent,
    PlantHazardSeverity.contact => Colors.orangeAccent,
    PlantHazardSeverity.lookalike => Colors.amber,
  };

  @override
  Widget build(BuildContext context) {
    final hazard = match.hazard;
    final color = colorFor(hazard.severity);
    final title = isSelected
        ? 'Caution: ${hazard.name}'
        : 'Caution: candidate #${match.candidateIndex + 1} may be ${hazard.name}';
    return Container(
      key: const ValueKey('plant-caution-banner'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        border: Border(left: BorderSide(color: color, width: 4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_rounded, color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$title · ${hazard.severity.label}',
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  hazard.summary,
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 2),
                const Text(
                  PlantSafetyService.disclaimer,
                  style: TextStyle(color: Colors.white38, fontSize: 10.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
