import 'package:flutter/material.dart';

import '../blocs/hike_calorie_prefs_cubit.dart';
import '../blocs/units_cubit.dart';
import '../models/hike_calorie_profile.dart';
import '../models/hike_track.dart';
import '../services/hike_calorie_calculator.dart';
import '../services/units.dart';

/// Opens the modal bottom sheet explaining the mathematical models, inputs,
/// assumptions, and expected accuracy behind Atlix's hike calorie estimates.
Future<void> showHikeCalorieInfoSheet(
  BuildContext context, {
  HikeTrack? track,
  double? liveCaloriesKcal,
  ValueChanged<HikeCalorieProfile>? onProfileUpdated,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.grey[900],
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.94,
      expand: false,
      builder: (sheetCtx, scrollController) => HikeCalorieInfoSheet(
        scrollController: scrollController,
        track: track,
        liveCaloriesKcal: liveCaloriesKcal,
        onProfileUpdated: onProfileUpdated,
      ),
    ),
  );
}

/// Opens a compact dialog to edit body weight, pack weight, and terrain
/// using the user's current [Units] (lb or kg).
Future<HikeCalorieProfile?> showHikeCalorieProfileDialog(
  BuildContext context, {
  required HikeCalorieProfile initial,
  String title = 'Hike Calorie Inputs',
}) async {
  final units = context.readUnits;
  final bodyCtrl = TextEditingController(
    text: initial.bodyWeightKg != null
        ? units.weightValueFromKg(initial.bodyWeightKg!).round().toString()
        : '',
  );
  final packCtrl = TextEditingController(
    text: initial.packWeightKg > 0
        ? units.weightValueFromKg(initial.packWeightKg).toStringAsFixed(1)
        : '0',
  );
  var selectedTerrain = initial.terrain;
  String? errorText;

  final result = await showDialog<HikeCalorieProfile>(
    context: context,
    builder: (dialogCtx) => StatefulBuilder(
      builder: (ctx, setState) {
        final defaultLabel = units.weightFromKg(
          HikeCalorieProfile.defaultBodyWeightKg,
        );
        return AlertDialog(
          backgroundColor: Colors.grey[900],
          title: Text(title, style: const TextStyle(color: Colors.white)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  key: const ValueKey('calorie-body-weight-input'),
                  controller: bodyCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Body Weight (${units.weightUnit})',
                    hintText: 'Default: $defaultLabel',
                    labelStyle: const TextStyle(color: Colors.white70),
                    hintStyle: const TextStyle(color: Colors.white38),
                    enabledBorder: const UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.white24),
                    ),
                    focusedBorder: const UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.orangeAccent),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('calorie-pack-weight-input'),
                  controller: packCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Pack / Gear Weight (${units.weightUnit})',
                    hintText: '0',
                    labelStyle: const TextStyle(color: Colors.white70),
                    hintStyle: const TextStyle(color: Colors.white38),
                    enabledBorder: const UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.white24),
                    ),
                    focusedBorder: const UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.orangeAccent),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Terrain Surface',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 6),
                DropdownButtonFormField<HikeTerrain>(
                  key: const ValueKey('calorie-terrain-dropdown'),
                  initialValue: selectedTerrain,
                  dropdownColor: Colors.grey[850],
                  isExpanded: true,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: const InputDecoration(
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.white24),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Colors.orangeAccent),
                    ),
                  ),
                  items: [
                    for (final t in HikeTerrain.values)
                      DropdownMenuItem(
                        value: t,
                        child: Text(
                          '${t.label} (η = ${t.factor.toStringAsFixed(1)})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => selectedTerrain = v);
                  },
                ),
                if (errorText != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    errorText!,
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text(
                'Cancel',
                style: TextStyle(color: Colors.white54),
              ),
            ),
            ElevatedButton(
              key: const ValueKey('calorie-profile-save'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.orangeAccent,
                foregroundColor: Colors.black,
              ),
              onPressed: () {
                final rawBody = bodyCtrl.text.trim();
                double? bodyKg;
                if (rawBody.isNotEmpty) {
                  final parsed = double.tryParse(rawBody);
                  if (parsed == null || parsed <= 0) {
                    setState(
                      () => errorText = 'Enter a valid body weight.',
                    );
                    return;
                  }
                  final kg = units.weightToKg(parsed);
                  if (kg < HikeCalorieProfile.minBodyWeightKg ||
                      kg > HikeCalorieProfile.maxBodyWeightKg) {
                    final minStr = units.weightFromKg(
                      HikeCalorieProfile.minBodyWeightKg,
                    );
                    final maxStr = units.weightFromKg(
                      HikeCalorieProfile.maxBodyWeightKg,
                    );
                    setState(
                      () => errorText =
                          'Body weight must be between $minStr and $maxStr.',
                    );
                    return;
                  }
                  bodyKg = kg;
                }

                final rawPack = packCtrl.text.trim();
                double packKg = 0.0;
                if (rawPack.isNotEmpty) {
                  final parsed = double.tryParse(rawPack);
                  if (parsed == null || parsed < 0) {
                    setState(
                      () => errorText = 'Enter a valid pack weight (0 or more).',
                    );
                    return;
                  }
                  final kg = units.weightToKg(parsed);
                  if (kg > HikeCalorieProfile.maxPackWeightKg) {
                    final maxStr = units.weightFromKg(
                      HikeCalorieProfile.maxPackWeightKg,
                    );
                    setState(
                      () => errorText = 'Pack weight cannot exceed $maxStr.',
                    );
                    return;
                  }
                  packKg = kg;
                }

                Navigator.pop(
                  dialogCtx,
                  HikeCalorieProfile(
                    bodyWeightKg: bodyKg,
                    packWeightKg: packKg,
                    terrain: selectedTerrain,
                  ),
                );
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    ),
  );

  bodyCtrl.dispose();
  packCtrl.dispose();
  return result;
}

/// Content of the Hike Calorie Model Info sheet.
class HikeCalorieInfoSheet extends StatelessWidget {
  final ScrollController? scrollController;
  final HikeTrack? track;
  final double? liveCaloriesKcal;
  final ValueChanged<HikeCalorieProfile>? onProfileUpdated;

  const HikeCalorieInfoSheet({
    super.key,
    this.scrollController,
    this.track,
    this.liveCaloriesKcal,
    this.onProfileUpdated,
  });

  @override
  Widget build(BuildContext context) {
    final units = context.units;
    final profile = context.hikeCalorieProfile;
    final prefsCubit = context.maybeHikeCaloriePrefsCubit;

    final shownKcal = track?.caloriesKcal ?? liveCaloriesKcal;
    final usedBodyKg = track?.bodyWeightKg ?? profile.effectiveBodyWeightKg;
    final usedPackKg = track?.packWeightKg ?? profile.effectivePackWeightKg;
    final usedTerrain = track?.terrainFactor != null
        ? HikeTerrain.fromFactor(track!.terrainFactor)
        : profile.terrain;
    final usedDefault =
        track?.usedDefaultBodyWeight ?? !profile.hasCustomBodyWeight;

    return SafeArea(
      top: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
            child: Row(
              children: [
                const Icon(
                  Icons.local_fire_department,
                  color: Colors.orangeAccent,
                  size: 22,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'How Hike Calories Are Estimated',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white70),
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Colors.white12),
          Expanded(
            child: ListView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
              children: [
                if (shownKcal != null) ...[
                  _Card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'ESTIMATE FOR THIS HIKE',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.7,
                              ),
                            ),
                            Text(
                              HikeCalorieCalculator.formatKcal(shownKcal),
                              style: const TextStyle(
                                color: Colors.orangeAccent,
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _InputRow(
                          label: 'Body weight',
                          value: usedDefault
                              ? '${units.weightFromKg(usedBodyKg)} (default)'
                              : units.weightFromKg(usedBodyKg),
                          highlight: usedDefault,
                        ),
                        _InputRow(
                          label: 'Pack weight',
                          value: units.weightFromKg(usedPackKg, decimals: 1),
                        ),
                        _InputRow(
                          label: 'Terrain',
                          value:
                              '${usedTerrain.label} (η = ${usedTerrain.factor.toStringAsFixed(1)})',
                        ),
                        if (usedDefault) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Using the 77 kg (${units.weightFromKg(HikeCalorieProfile.defaultBodyWeightKg)}) default. Set your own weight for a more accurate estimate.',
                            style: const TextStyle(
                              color: Colors.amberAccent,
                              fontSize: 12,
                            ),
                          ),
                        ],
                        if (prefsCubit != null || onProfileUpdated != null) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              key: const ValueKey('calorie-info-edit-inputs'),
                              icon: const Icon(Icons.tune, size: 16),
                              label: const Text('Edit Weight, Pack & Terrain'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.orangeAccent,
                                side: const BorderSide(
                                  color: Colors.orangeAccent,
                                ),
                              ),
                              onPressed: () async {
                                final updated =
                                    await showHikeCalorieProfileDialog(
                                      context,
                                      initial: profile,
                                    );
                                if (updated == null) return;
                                await prefsCubit?.update(updated);
                                onProfileUpdated?.call(updated);
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                const _SectionTitle('MATHEMATICAL MODELS'),
                const _BodyText(
                  'Atlix estimates gross energy expenditure using the U.S. Army '
                  'Research Institute of Environmental Medicine (USARIEM) Load '
                  'Carriage Decision Aid (LCDA) backpacking equation combined '
                  'with the LCDA graded walking equation and published terrain '
                  'coefficients:',
                ),
                const SizedBox(height: 8),
                const _FormulaCard(
                  title: '1. LCDA Backpacking & Terrain Equation (Looney et al., 2022)',
                  formula:
                      'Ṁ (W/kg) = Ṁ_Rest + [0.19 + η · (1.78·S^0.58 + 0.27·S^4 + Ṁ_Grade)] · (1 + 1.96·L_Bp^1.36)',
                  notes:
                      'S = walking speed (m/s), L_Bp = pack mass / body mass, '
                      'η = terrain factor, Ṁ_Rest = 1.25 W/kg (giving 1.44 W/kg '
                      'unloaded standing rate per Looney et al., 2019).',
                ),
                const SizedBox(height: 8),
                const _FormulaCard(
                  title: '2. Uphill & Downhill Grade Term (Looney et al., 2019)',
                  formula:
                      'Ṁ_Grade (W/kg) = 34 · S · G · (1 − 1.05^(1 − 1.1^(100·G + 32)))',
                  notes:
                      'G = decimal grade (rise / run). Captures uphill climbing '
                      'cost, moderate downhill energy savings (~−10% grade), and '
                      'steep downhill eccentric braking cost.',
                ),
                const SizedBox(height: 8),
                const _FormulaCard(
                  title: '3. Power to Calories',
                  formula: 'kcal = (Ṁ · W · Δt) / 4184',
                  notes:
                      'W = body mass (kg), Δt = segment duration (s), '
                      '1 kcal = 4,184 J (thermochemical kilocalorie).',
                ),
                const SizedBox(height: 14),
                const _SectionTitle('WHAT IS INCLUDED & ASSUMED'),
                const _Bullet(
                  'Gross calories: includes your resting and standing metabolic '
                  'burn during active hike time (consistent with Garmin, Apple '
                  'Watch, and USARIEM LCDA). Paused time is excluded.',
                ),
                const _Bullet(
                  'GPS noise filtering: raw GPS/barometric altitudes are '
                  'smoothed with a 5-point binomial filter, and tracks are '
                  'resampled into ≥20 m or ≥15 s windows before computing speed '
                  'and grade.',
                ),
                const _Bullet(
                  'Stops & clamps: speeds below 0.25 m/s (0.9 km/h) are scored '
                  'as standing to reject GPS jitter. Speed is clamped to '
                  '0–2.5 m/s and grade to ±40% (the model\'s validated range).',
                ),
                const _Bullet(
                  'Default terrain is Trail / Dirt Road (η = 1.1). Terrain '
                  'coefficients range from 1.0 (paved) to 3.3 (deep soft snow) '
                  'per Soule & Goldman (1972) and Pandolf et al. (1977).',
                ),
                const SizedBox(height: 14),
                const _SectionTitle('ACCURACY & LIMITATIONS'),
                const _BodyText(
                  'This number is a biomechanical estimate, not a direct '
                  'measurement. In laboratory validation the LCDA equation '
                  'achieved a concordance correlation of 0.93–0.96 (±0.6 W/kg), '
                  'but in real outdoor hiking expect roughly ±10–20% variation. '
                  'Phase 1 does not yet account for heart rate, age, sex, body '
                  'composition, aerobic fitness, wind, extreme cold/heat, '
                  'hands-on scrambling, or GPS altitude drift.',
                ),
                const SizedBox(height: 14),
                const _SectionTitle('CITATIONS'),
                const _Bullet(
                  'Looney DP, Lavoie EM, Vangala SV, Holden LD, Figueiredo PS, '
                  'Friedl KE, Potter AW (2022). Modeling the Metabolic Costs of '
                  'Heavy Military Backpacking. Med Sci Sports Exerc, '
                  '54(4):646–654.',
                ),
                const _Bullet(
                  'Looney DP, Santee WR, Hansen EO, Bonventre PJ, Chalmers CR, '
                  'Potter AW (2019). Estimating Energy Expenditure during Level, '
                  'Uphill, and Downhill Walking. Med Sci Sports Exerc, '
                  '51(9):1954–1959.',
                ),
                const _Bullet(
                  'Soule RG, Goldman RF (1972). Terrain coefficients for energy '
                  'cost prediction. J Appl Physiol, 32(5):706–708; Pandolf KB, '
                  'Givoni B, Goldman RF (1977). J Appl Physiol, 43(4):577–581.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  final Widget child;
  const _Card({required this.child});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.grey[850],
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Colors.white12),
    ),
    child: child,
  );
}

class _InputRow extends StatelessWidget {
  final String label;
  final String value;
  final bool highlight;

  const _InputRow({
    required this.label,
    required this.value,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: Colors.white60, fontSize: 13)),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(
              color: highlight ? Colors.amberAccent : Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    ),
  );
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: const TextStyle(
        color: Colors.white54,
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.8,
      ),
    ),
  );
}

class _BodyText extends StatelessWidget {
  final String text;
  const _BodyText(this.text);

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
  );
}

class _FormulaCard extends StatelessWidget {
  final String title;
  final String formula;
  final String notes;

  const _FormulaCard({
    required this.title,
    required this.formula,
    required this.notes,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.black38,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: Colors.white12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        SelectableText(
          formula,
          style: const TextStyle(
            color: Colors.tealAccent,
            fontFamily: 'monospace',
            fontSize: 12,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          notes,
          style: const TextStyle(
            color: Colors.white60,
            fontSize: 11.5,
            height: 1.35,
          ),
        ),
      ],
    ),
  );
}

class _Bullet extends StatelessWidget {
  final String text;
  const _Bullet(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '• ',
          style: TextStyle(color: Colors.orangeAccent, fontSize: 13),
        ),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12.5,
              height: 1.38,
            ),
          ),
        ),
      ],
    ),
  );
}
