import 'dart:math';

import 'ballistics_catalog.dart';
import 'weapon_profile.dart';

enum DragModel { g1, g7 }

enum TwistDirection { right, left }

/// Allowed range (inches) for a user-entered custom bullet diameter.
/// Covers .17 rimfire (0.172) up to big-bore rifle (.700 NE ~0.700).
const double kMinCustomBulletDiameterIn = 0.170;
const double kMaxCustomBulletDiameterIn = 0.750;

class RifleProfile extends WeaponProfile {
  /// Display name of the cartridge (catalog name, or the user's custom name).
  final String caliber;

  /// Catalog cartridge id (see [kCaliberTable]); null for a custom calibre
  /// or a legacy profile whose free-text calibre matched no catalog entry.
  final String? caliberId;

  /// Bullet diameter (in) the user entered for a custom calibre. Ignored
  /// when [caliberId] resolves to a catalog cartridge.
  final double? customBulletDiameterInches;
  final double barrelLengthInches;
  final double twistRateInches; // 1:X twist
  final TwistDirection twistDirection;
  final double sightHeightInches;
  final double zeroDistanceYards;
  final double clickValueMoa; // MOA per click
  final double muzzleVelocityFps;
  final double bulletWeightGrains;
  final double ballisticCoefficient;
  final DragModel dragModel;

  RifleProfile({
    super.id,
    required super.name,
    required this.caliber,
    this.caliberId,
    this.customBulletDiameterInches,
    required this.barrelLengthInches,
    required this.twistRateInches,
    this.twistDirection = TwistDirection.right,
    required this.sightHeightInches,
    required this.zeroDistanceYards,
    required this.clickValueMoa,
    required this.muzzleVelocityFps,
    required this.bulletWeightGrains,
    required this.ballisticCoefficient,
    required this.dragModel,
  });

  /// Sensible default: .308 Win 175gr SMK
  factory RifleProfile.default308() => RifleProfile(
    name: 'Tikka T3X Varmint - Federal 175 Matchking',
    caliber: '.308 Win',
    caliberId: '308win',
    barrelLengthInches: 24,
    twistRateInches: 11,
    twistDirection: TwistDirection.right,
    sightHeightInches: 1.75,
    zeroDistanceYards: 100,
    clickValueMoa: 0.25,
    muzzleVelocityFps: 2642,
    bulletWeightGrains: 175,
    ballisticCoefficient: 0.224,
    dragModel: DragModel.g7,
  );

  @override
  WeaponType get weaponType => WeaponType.rifle;

  /// Default twist rate (1:X inches) by rifle caliber if not explicitly configured.
  /// Catalog calibers use their SAAMI twist; unknown text falls back to a
  /// heuristic.
  static double defaultTwistRateForCaliber(String caliber) {
    final spec = CaliberSpec.lookup(caliber);
    if (spec != null) return spec.defaultTwistIn;
    final c = caliber.toLowerCase();
    if (c.contains('223') || c.contains('5.56') || c.contains('.22')) {
      return 8.0;
    }
    if (c.contains('243') || c.contains('6mm') || c.contains('.24')) {
      return 9.25;
    }
    if (c.contains('6.5') || c.contains('260') || c.contains('.26')) return 8.0;
    if (c.contains('270') || c.contains('.27')) return 10.0;
    if (c.contains('7mm') || c.contains('284') || c.contains('.28')) return 9.0;
    if (c.contains('308') ||
        c.contains('30-06') ||
        c.contains('300') ||
        c.contains('7.62') ||
        c.contains('.30')) {
      return 11.0;
    }
    if (c.contains('338') || c.contains('.33')) return 9.3;
    return 10.0;
  }

  /// Bullet diameter in inches derived from caliber.
  /// Catalog calibers resolve their exact SAAMI bullet diameter; unknown
  /// text falls back to a heuristic.
  static double bulletDiameterForCaliber(String caliber) {
    final spec = CaliberSpec.lookup(caliber);
    if (spec != null) return spec.bulletDiameterIn;
    final c = caliber.toLowerCase();
    if (c.contains('223') || c.contains('5.56') || c.contains('.22')) {
      return 0.224;
    }
    if (c.contains('243') || c.contains('6mm') || c.contains('.24')) {
      return 0.243;
    }
    if (c.contains('6.5') || c.contains('260') || c.contains('.26')) {
      return 0.264;
    }
    if (c.contains('270') || c.contains('.27')) return 0.277;
    if (c.contains('7mm') || c.contains('284') || c.contains('.28')) {
      return 0.284;
    }
    if (c.contains('308') ||
        c.contains('30-06') ||
        c.contains('300') ||
        c.contains('7.62') ||
        c.contains('.30')) {
      return 0.308;
    }
    if (c.contains('338') || c.contains('.33')) return 0.338;
    return 0.308;
  }

  /// Validate a custom bullet diameter typed by the user (inches).
  /// Returns an error message, or null when valid.
  /// Parse a bullet diameter in inches; accepts a comma decimal ("0,243")
  /// as typed on fr-CA keyboards. Returns null when not a number.
  static double? parseBulletDiameter(String? text) {
    final t = (text ?? '').trim().replaceAll(',', '.');
    if (t.isEmpty) return null;
    final v = double.tryParse(t);
    if (v == null || v.isNaN || v.isInfinite) return null;
    return v;
  }

  static String? validateCustomBulletDiameter(String? text) {
    final t = text?.trim() ?? '';
    if (t.isEmpty) return 'Bullet diameter is required';
    final v = parseBulletDiameter(t);
    if (v == null || v.isNaN || v.isInfinite) {
      return 'Enter the diameter in inches, e.g. 0.224';
    }
    if (v < kMinCustomBulletDiameterIn || v > kMaxCustomBulletDiameterIn) {
      return 'Must be between 0.170" and 0.750"';
    }
    return null;
  }

  /// Catalog cartridge for this profile: by [caliberId], else (legacy
  /// profiles) by matching the free-text [caliber] name.
  CaliberSpec? get caliberSpec {
    if (caliberId != null) return CaliberSpec.byId(caliberId!);
    if (customBulletDiameterInches != null) return null;
    return CaliberSpec.lookup(caliber);
  }

  /// True when the bullet diameter comes from the cartridge catalog or a
  /// validated custom entry (not the legacy text heuristic).
  bool get hasValidatedDiameter =>
      caliberSpec != null || _validCustom(customBulletDiameterInches);

  static bool _validCustom(double? d) =>
      d != null &&
      d >= kMinCustomBulletDiameterIn &&
      d <= kMaxCustomBulletDiameterIn;

  /// Effective twist rate: stored twist rate if positive, or default for caliber.
  double get effectiveTwistRate {
    if (twistRateInches > 0) return twistRateInches;
    return caliberSpec?.defaultTwistIn ?? defaultTwistRateForCaliber(caliber);
  }

  /// Bullet diameter in inches used by the ballistic engine (Miller
  /// stability -> spin drift): catalog cartridge diameter, else the
  /// validated custom diameter, else (legacy text only) the heuristic.
  double get bulletDiameterInches {
    final spec = caliberSpec;
    if (spec != null) return spec.bulletDiameterIn;
    final custom = customBulletDiameterInches;
    if (_validCustom(custom)) return custom!;
    return bulletDiameterForCaliber(caliber);
  }

  /// Sectional density (lb/in^2) = weight(lb) / diameter^2.
  double get sectionalDensity {
    final d = bulletDiameterInches;
    if (d <= 0) return 0;
    return bulletWeightGrains / 7000.0 / (d * d);
  }

  /// Miller gyroscopic stability factor (SG).
  ///
  /// SG = [30 * m / (T^2 * d * l * (1 + l^2))] * (v0 / 2800)^(1/3)
  /// where m is bullet weight in grains, T is twist rate in inches,
  /// d is diameter in inches, and l is bullet length in calibers (L / d).
  double get gyroscopicStability {
    final m = bulletWeightGrains;
    final d = bulletDiameterInches;
    final T = effectiveTwistRate;
    // Estimate bullet length from mass and copper/lead density (2758 gr/in³):
    // Boat-tail spitzer volume is ~68% of bounding cylinder.
    final volIn3 = m / 2758.0;
    final cylArea = pi / 4.0 * d * d;
    final lengthInches = volIn3 / (0.68 * cylArea);
    final l = lengthInches / d;
    final vRatio = pow(muzzleVelocityFps / 2800.0, 1.0 / 3.0);
    final denom = T * T * d * l * (1.0 + l * l);
    if (denom <= 0) return 1.5;
    final sg = (30.0 * m / denom) * vRatio;
    return sg.clamp(0.5, 5.0).toDouble();
  }

  /// Litz spin drift approximation in inches for time-of-flight [tofSec].
  ///
  /// SD = 1.25 * (SG + 1.2) * t^1.83 (inches)
  /// Positive value = drift to the right for right-hand twist.
  double spinDriftInches(double tofSec) {
    if (tofSec <= 0) return 0.0;
    final sg = gyroscopicStability;
    final mag = 1.25 * (sg + 1.2) * pow(tofSec, 1.83);
    return twistDirection == TwistDirection.left ? -mag : mag;
  }

  // Hive stores raw JSON, so model must convert to/from Map<String, dynamic>
  @override
  Map<String, dynamic> toJson() => {
    'weaponType': weaponType.name,
    'id': id,
    'name': name,
    'caliber': caliber,
    'caliberId': caliberId,
    'customBulletDiameterInches': customBulletDiameterInches,
    // Informational only (resolved value); fromJson re-derives it.
    'bulletDiameterInches': bulletDiameterInches,
    'barrelLengthInches': barrelLengthInches,
    'twistRateInches': twistRateInches,
    'twistDirection': twistDirection.name,
    'sightHeightInches': sightHeightInches,
    'zeroDistanceYards': zeroDistanceYards,
    'clickValueMoa': clickValueMoa,
    'muzzleVelocityFps': muzzleVelocityFps,
    'bulletWeightGrains': bulletWeightGrains,
    'ballisticCoefficient': ballisticCoefficient,
    'dragModel': dragModel.name,
  };

  factory RifleProfile.fromJson(Map<String, dynamic> json) {
    final caliber = json['caliber'] as String;
    final custom = (json['customBulletDiameterInches'] as num?)?.toDouble();
    // Legacy profiles (before structured calibres) only stored the text;
    // migrate them to a catalog id when the text resolves to one.
    String? caliberId = json['caliberId'] as String?;
    if (caliberId != null && CaliberSpec.byId(caliberId) == null) {
      caliberId = null;
    }
    if (caliberId == null && custom == null) {
      caliberId = CaliberSpec.lookup(caliber)?.id;
    }
    return RifleProfile._fromJson(json, caliber, caliberId, custom);
  }

  factory RifleProfile._fromJson(
    Map<String, dynamic> json,
    String caliber,
    String? caliberId,
    double? custom,
  ) => RifleProfile(
    id: json['id'] as String?,
    name: json['name'] as String,
    caliber: caliber,
    caliberId: caliberId,
    customBulletDiameterInches: custom,
    barrelLengthInches: (json['barrelLengthInches'] as num).toDouble(),
    twistRateInches: (json['twistRateInches'] as num).toDouble(),
    twistDirection: json['twistDirection'] != null
        ? TwistDirection.values.byName(json['twistDirection'] as String)
        : TwistDirection.right,
    sightHeightInches: (json['sightHeightInches'] as num).toDouble(),
    zeroDistanceYards: (json['zeroDistanceYards'] as num).toDouble(),
    clickValueMoa: (json['clickValueMoa'] as num).toDouble(),
    muzzleVelocityFps: (json['muzzleVelocityFps'] as num).toDouble(),
    bulletWeightGrains: (json['bulletWeightGrains'] as num).toDouble(),
    ballisticCoefficient: (json['ballisticCoefficient'] as num).toDouble(),
    dragModel: DragModel.values.byName(json['dragModel'] as String),
  );

  // tells Equatable which fields to compare
  @override
  List<Object?> get props => [
    weaponType,
    id,
    name,
    caliber,
    caliberId,
    customBulletDiameterInches,
    barrelLengthInches,
    twistRateInches,
    twistDirection,
    sightHeightInches,
    zeroDistanceYards,
    clickValueMoa,
    muzzleVelocityFps,
    bulletWeightGrains,
    ballisticCoefficient,
    dragModel,
  ];
}
