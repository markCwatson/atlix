import 'dart:convert';

import '../../models/calibration_record.dart';
import '../../models/calibration_session.dart';
import '../../models/camp_target.dart';
import '../../models/gpx_route.dart';
import '../../models/hike_track.dart';
import '../../models/plant_result.dart';
import '../../models/poi.dart';
import '../../models/saved_line.dart';
import '../../models/track_result.dart';
import '../../models/trip.dart';
import '../../models/unit_system.dart';
import '../../models/activity_profile.dart';
import '../../models/weapon_profile.dart';
import '../../models/weather_profile.dart';
import '../navigation_launcher.dart';

/// Decodes a list-domain record through the app's own model, the same way
/// the app reads it from Hive. Throws when the record can't be read.
void decodeListRecord(String domain, Map<String, dynamic> r) {
  switch (domain) {
    case 'waypoints':
      Poi.fromJson(r);
    case 'track_ids':
      TrackResult.fromJson(r);
    case 'plant_ids':
      PlantResult.fromJson(r);
    case 'trips':
      Trip.fromJson(r);
    case 'hikes':
      HikeTrack.fromJson(r);
    case 'lines':
      SavedLine.fromJson(r);
    case 'weapon_profiles':
      WeaponProfile.fromJson(r);
    case 'weather_profiles':
      WeatherProfile.fromJson(r);
    default:
      throw ArgumentError('unknown domain $domain');
  }
}

/// Decodes a keyed-domain value. Throws when it can't be read.
void decodeKeyedValue(String key, Object? value) {
  if (key.startsWith('route:')) {
    GpxRoute.fromJson((value as Map).cast<String, dynamic>());
  } else if (key.startsWith('cal_')) {
    CalibrationRecord.fromJson((value as Map).cast<String, dynamic>());
  } else if (key.startsWith('sessions_')) {
    for (final s in value as List) {
      CalibrationSession.fromJson((s as Map).cast<String, dynamic>());
    }
  } else {
    throw ArgumentError('unknown key $key');
  }
}

/// Whether [value] is a valid stored value for setting [box]/[key].
bool isValidSettingValue(String box, String key, Object? value) {
  bool inNames(List<Enum> values) =>
      value is String && values.any((e) => e.name == value);
  try {
    switch ('$box/$key') {
      case 'settings/units_system':
        return inNames(MeasurementSystem.values);
      case 'settings/units_temperature':
        return inNames(TemperatureUnit.values);
      case 'settings/activity_profile':
        return inNames(ActivityProfile.values);
      case 'settings/directions_maps_app':
        return inNames(MapsApp.values);
      case 'settings/back_to_camp_target':
        return value is String &&
            CampTarget.fromJson(
                  (jsonDecode(value) as Map).cast<String, dynamic>(),
                ) !=
                null;
      case 'profiles/active_index':
        return value is String && (int.tryParse(value) ?? -1) >= 0;
      case 'gpx_routes/active_route_id':
        return value is String && value.isNotEmpty;
      case 'waypoint_prefs/recent_types':
        return value is String &&
            (jsonDecode(value) as List).every((e) => e is String);
      case 'pattern_prefs/hidden_circles':
        return value is List && value.every((e) => e is String);
    }
  } catch (_) {
    return false;
  }
  return false;
}
