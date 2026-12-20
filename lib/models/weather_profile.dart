import 'package:equatable/equatable.dart';

import 'location_weather.dart';

/// A saved weather profile.
///
/// Legacy (v1) records are a single wind sample auto-saved by the wind
/// overlay: [windSpeedMph] / [windDirectionDeg] at a point and time.
/// v2 records are explicit "Save for offline" snapshots: a named 10 km
/// circle around [latitude]/[longitude] plus the full [weather] forecast
/// (current, 7-day hourly and daily), so playback works offline and shows
/// more than wind. v2 records keep the legacy wind fields populated from
/// the snapshot's current wind.
class WeatherProfile extends Equatable {
  /// Radius of the saved area for new snapshots: a 10 km circle.
  static const double defaultRadiusMeters = 10000.0;

  /// Format version written for new snapshots.
  static const int currentVersion = 2;

  final String id;

  /// Human-readable label (e.g. "Cabin — Mar 24, 6:00 AM").
  final String label;

  /// Saved spot / centre of the saved area.
  final double latitude;
  final double longitude;

  /// Wind speed in mph.
  final double windSpeedMph;

  /// Meteorological bearing in degrees (direction wind blows FROM).
  final double windDirectionDeg;

  /// The time this weather is for (current time for "Now", forecast time for "Later").
  final DateTime targetTime;

  /// When this profile was fetched.
  final DateTime fetchedAt;

  /// 1 for legacy wind-only records, 2 for full snapshots.
  final int version;

  /// User-editable name (v2). Null for legacy records.
  final String? name;

  /// Radius of the saved area in metres.
  final double radiusMeters;

  /// When the snapshot was saved (UTC). Null for legacy records.
  final DateTime? savedAtUtc;

  /// UTC offset of the saved location, when known.
  final int? utcOffsetSeconds;

  /// Full forecast snapshot (v2). Null for legacy wind-only records.
  final LocationWeather? weather;

  const WeatherProfile({
    required this.id,
    required this.label,
    required this.latitude,
    required this.longitude,
    required this.windSpeedMph,
    required this.windDirectionDeg,
    required this.targetTime,
    required this.fetchedAt,
    this.version = 1,
    this.name,
    this.radiusMeters = defaultRadiusMeters,
    this.savedAtUtc,
    this.utcOffsetSeconds,
    this.weather,
  });

  /// Creates a v2 snapshot of [weather] for the 10 km circle around
  /// [latitude]/[longitude].
  factory WeatherProfile.snapshot({
    required String id,
    required String name,
    required double latitude,
    required double longitude,
    required LocationWeather weather,
    DateTime? savedAt,
    double radiusMeters = defaultRadiusMeters,
  }) {
    final saved = (savedAt ?? DateTime.now()).toUtc();
    final dir = weather.current.windDirectionDeg;
    final speed = weather.current.windSpeedMph;
    return WeatherProfile(
      id: id,
      label: '$name — ${compassLabel(dir)} ${speed.round()} mph',
      latitude: latitude,
      longitude: longitude,
      windSpeedMph: speed,
      windDirectionDeg: dir,
      targetTime: saved,
      fetchedAt: saved,
      version: currentVersion,
      name: name,
      radiusMeters: radiusMeters,
      savedAtUtc: saved,
      utcOffsetSeconds: weather.utcOffsetSeconds,
      weather: weather,
    );
  }

  /// True when this record carries a full forecast snapshot.
  bool get hasSnapshot => weather != null;

  /// Name shown in the saved list.
  String get displayName {
    final n = name?.trim();
    if (n != null && n.isNotEmpty) return n;
    return label;
  }

  /// When this profile was saved/fetched, in UTC.
  DateTime get savedTimeUtc => (savedAtUtc ?? fetchedAt).toUtc();

  double get centerLat => latitude;
  double get centerLon => longitude;

  WeatherProfile copyWith({
    String? name,
    LocationWeather? weather,
    DateTime? savedAtUtc,
  }) {
    final w = weather ?? this.weather;
    final saved = savedAtUtc ?? this.savedAtUtc;
    return WeatherProfile(
      id: id,
      label: label,
      latitude: latitude,
      longitude: longitude,
      windSpeedMph: w?.current.windSpeedMph ?? windSpeedMph,
      windDirectionDeg: w?.current.windDirectionDeg ?? windDirectionDeg,
      targetTime: targetTime,
      fetchedAt: savedAtUtc?.toUtc() ?? fetchedAt,
      version: w != null ? currentVersion : version,
      name: name ?? this.name,
      radiusMeters: radiusMeters,
      savedAtUtc: saved?.toUtc(),
      utcOffsetSeconds: w?.utcOffsetSeconds ?? utcOffsetSeconds,
      weather: w,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'latitude': latitude,
    'longitude': longitude,
    'windSpeedMph': windSpeedMph,
    'windDirectionDeg': windDirectionDeg,
    'targetTime': targetTime.toIso8601String(),
    'fetchedAt': fetchedAt.toIso8601String(),
    if (version >= currentVersion || weather != null) ...{
      'version': currentVersion,
      if (name != null) 'name': name,
      'centerLat': latitude,
      'centerLon': longitude,
      'radiusMeters': radiusMeters,
      'savedAt': (savedAtUtc ?? fetchedAt).toUtc().toIso8601String(),
      if (utcOffsetSeconds != null) 'utcOffsetSeconds': utcOffsetSeconds,
      if (weather != null) 'weather': weather!.toJson(),
    },
  };

  /// Reads legacy wind-only records and v2 snapshots. A v2 record whose
  /// snapshot can't be read falls back to a legacy wind-only profile.
  factory WeatherProfile.fromJson(Map<String, dynamic> json) {
    double? num_(Object? v) => v is num ? v.toDouble() : null;
    final lat = num_(json['latitude']) ?? num_(json['centerLat']);
    final lon = num_(json['longitude']) ?? num_(json['centerLon']);
    if (json['id'] is! String || lat == null || lon == null) {
      throw const FormatException('weather profile missing id/location');
    }
    final fetchedAt =
        DateTime.tryParse('${json['fetchedAt']}') ??
        DateTime.tryParse('${json['savedAt']}') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final targetTime = DateTime.tryParse('${json['targetTime']}') ?? fetchedAt;
    final weather = LocationWeather.fromJson(json['weather']);
    final version =
        (json['version'] as num?)?.toInt() ?? (weather != null ? 2 : 1);
    return WeatherProfile(
      id: json['id'] as String,
      label: json['label'] is String ? json['label'] as String : '',
      latitude: lat,
      longitude: lon,
      windSpeedMph:
          num_(json['windSpeedMph']) ?? weather?.current.windSpeedMph ?? 0,
      windDirectionDeg:
          num_(json['windDirectionDeg']) ??
          weather?.current.windDirectionDeg ??
          0,
      targetTime: targetTime,
      fetchedAt: fetchedAt,
      version: weather != null ? version : 1,
      name: json['name'] is String ? json['name'] as String : null,
      radiusMeters: num_(json['radiusMeters']) ?? defaultRadiusMeters,
      savedAtUtc: DateTime.tryParse('${json['savedAt']}')?.toUtc(),
      utcOffsetSeconds:
          (json['utcOffsetSeconds'] as num?)?.toInt() ??
          weather?.utcOffsetSeconds,
      weather: weather,
    );
  }

  @override
  List<Object?> get props => [id, name, savedAtUtc, weather, windSpeedMph];

  /// Cardinal/intercardinal compass label for a meteorological bearing.
  static String compassLabel(double deg) {
    const labels = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    final i = ((deg % 360 + 22.5) / 45).floor() % 8;
    return labels[i];
  }
}
