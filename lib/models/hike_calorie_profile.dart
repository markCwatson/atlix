import 'package:equatable/equatable.dart';

/// Surface terrain factor (eta) for load-carriage energy expenditure.
///
/// Coefficients come directly from Soule & Goldman (1972), J. Appl. Physiol.
/// 32(5):706-708 and Pandolf et al. (1977), J. Appl. Physiol. 43(4):577-581
/// (Fig. 5).
enum HikeTerrain {
  paved(1.0, 'Paved / Asphalt', 'Road, sidewalk, smooth hard surface'),
  trail(1.1, 'Trail / Dirt Road', 'Packed trail, gravel or dirt road'),
  lightBrush(1.2, 'Light Brush / Off-Trail', 'Grass, light woods, uneven ground'),
  packedSnow(1.3, 'Hard-Packed Snow', 'Firm snowshoe or packed snow trail'),
  heavyBrush(1.5, 'Heavy Brush / Thick Woods', 'Dense undergrowth, blowdowns'),
  swamp(1.8, 'Swamp / Bog', 'Wet, soft, muddy ground'),
  looseSand(2.1, 'Loose Sand', 'Dry beach or dune sand'),
  deepSnow(3.3, 'Deep Soft Snow', 'Soft snow ~25 cm (10 in) footprint depth');

  /// Dimensionless terrain coefficient (eta) used in the LCDA / Pandolf models.
  final double factor;

  /// Short user-facing name.
  final String label;

  /// Brief description of the surface.
  final String description;

  const HikeTerrain(this.factor, this.label, this.description);

  /// Parse a persisted enum [name], defaulting to [HikeTerrain.trail].
  static HikeTerrain fromName(Object? raw) {
    if (raw is String) {
      for (final t in values) {
        if (t.name == raw) return t;
      }
    }
    return HikeTerrain.trail;
  }

  /// Closest terrain preset for a stored numeric [factor].
  static HikeTerrain fromFactor(double? factor) {
    if (factor == null || !factor.isFinite) return HikeTerrain.trail;
    var best = HikeTerrain.trail;
    var bestDiff = (best.factor - factor).abs();
    for (final t in values) {
      final diff = (t.factor - factor).abs();
      if (diff < bestDiff) {
        best = t;
        bestDiff = diff;
      }
    }
    return best;
  }
}

/// User inputs for hike calorie estimation.
class HikeCalorieProfile extends Equatable {
  /// Default body weight when the user has not entered one yet: 77.0 kg
  /// (~170 lb), the mean body mass of the Looney et al. (2022) derivation
  /// cohort (77 +/- 15 kg).
  static const double defaultBodyWeightKg = 77.0;

  static const double minBodyWeightKg = 25.0;
  static const double maxBodyWeightKg = 250.0;
  static const double maxPackWeightKg = 100.0;

  static const HikeCalorieProfile defaults = HikeCalorieProfile();

  /// User's body weight in kilograms, or null if not yet configured.
  final double? bodyWeightKg;

  /// Carried pack / gear weight in kilograms (0 = no pack).
  final double packWeightKg;

  /// Default walking surface terrain factor.
  final HikeTerrain terrain;

  const HikeCalorieProfile({
    this.bodyWeightKg,
    this.packWeightKg = 0.0,
    this.terrain = HikeTerrain.trail,
  });

  /// True when the user explicitly entered their body weight.
  bool get hasCustomBodyWeight => bodyWeightKg != null;

  /// Body weight used in calculations (user's value or [defaultBodyWeightKg]).
  double get effectiveBodyWeightKg =>
      (bodyWeightKg ?? defaultBodyWeightKg).clamp(
        minBodyWeightKg,
        maxBodyWeightKg,
      );

  /// Clamped pack weight in kilograms.
  double get effectivePackWeightKg =>
      packWeightKg.clamp(0.0, maxPackWeightKg);

  /// Backpack load relative to body mass (L_Bp = L / W).
  double get loadRatio => effectiveBodyWeightKg > 0
      ? (effectivePackWeightKg / effectiveBodyWeightKg).clamp(0.0, 1.5)
      : 0.0;

  HikeCalorieProfile copyWith({
    double? bodyWeightKg,
    bool clearBodyWeight = false,
    double? packWeightKg,
    HikeTerrain? terrain,
  }) => HikeCalorieProfile(
    bodyWeightKg: clearBodyWeight
        ? null
        : (bodyWeightKg ?? this.bodyWeightKg),
    packWeightKg: packWeightKg ?? this.packWeightKg,
    terrain: terrain ?? this.terrain,
  );

  @override
  List<Object?> get props => [bodyWeightKg, packWeightKg, terrain];
}
