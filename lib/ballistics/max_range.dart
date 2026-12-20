import '../models/weapon_profile.dart';

/// Longest shot (horizontal yards) Atlix will compute for a rifle.
///
/// Beyond this the point-mass model stops being meaningful (bullets are deep
/// subsonic with hundreds of feet of drop), and slow loads can hit the
/// solver's 10 s integration limit, which used to return a bogus solution.
const double kMaxRifleRangeYards = 1500.0;

/// Longest shot (horizontal yards) Atlix will compute for a shotgun.
///
/// Matches the upper bound of the shotgun effective-range search.
const double kMaxShotgunRangeYards = 200.0;

/// Maximum ballistics range (yards) for [type].
double maxRangeYardsFor(WeaponType type) => switch (type) {
  WeaponType.rifle => kMaxRifleRangeYards,
  WeaponType.shotgun => kMaxShotgunRangeYards,
};

/// True when a shot of [rangeYards] is farther than the limit for [type].
/// The limit itself is allowed.
bool exceedsMaxRange(double rangeYards, WeaponType type) =>
    rangeYards > maxRangeYardsFor(type) + _rangeToleranceYards;

/// Tolerance (yards) so a target at exactly the limit is not rejected by
/// floating-point noise in the distance calculation.
const double _rangeToleranceYards = 1e-6;

/// User-facing message for a shot beyond the limit, e.g.
/// "Target too far (max 1,500 yd)". Ballistics always uses yards.
String targetTooFarMessage(WeaponType type) {
  final max = maxRangeYardsFor(type).round();
  final text = max >= 1000
      ? '${max ~/ 1000},${(max % 1000).toString().padLeft(3, '0')}'
      : '$max';
  return 'Target too far (max $text yd)';
}

/// True for the range-limit messages ("Target too far (max ...)", "Target
/// too close"), which are shown as warnings; other shot errors are failures.
bool isRangeLimitMessage(String message) =>
    message.startsWith('Target too far') || message == 'Target too close';
