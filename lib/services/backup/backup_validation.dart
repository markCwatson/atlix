import 'dart:convert';

import '../../models/activity_profile.dart';
import '../thermals/thermal_model.dart';
import '../../models/calibration_record.dart';
import '../../models/calibration_session.dart';
import '../../models/camp_target.dart';
import '../../models/camping_trip.dart';
import '../../models/campsite.dart';
import '../../models/gpx_route.dart';
import '../../models/hike_calorie_profile.dart';
import '../../models/hike_track.dart';
import '../../models/hunting_spot.dart';
import '../../models/plant_result.dart';
import '../../models/poi.dart';
import '../../models/stand_group.dart';
import '../../models/waypoint_folder.dart';
import '../../models/saved_line.dart';
import '../../models/track_result.dart';
import '../../models/trip.dart';
import '../../models/unit_system.dart';
import '../../models/weapon_profile.dart';
import '../../models/weather_profile.dart';
import '../navigation_launcher.dart';
import '../sky/sky_layers.dart';

/// Decodes a list-domain record through the app's own model, the same way
/// the app reads it from Hive. Throws when the record can't be read.
void decodeListRecord(String domain, Map<String, dynamic> r) {
  switch (domain) {
    case 'waypoint_folders':
      WaypointFolder.fromJson(r);
    case 'stand_groups':
      StandGroup.fromJson(r);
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
void decodeKeyedValue(String domainId, String key, Object? value) {
  switch (domainId) {
    case 'gpx_routes':
      if (!key.startsWith('route:')) throw ArgumentError('unknown key $key');
      GpxRoute.fromJson((value as Map).cast<String, dynamic>());
    case 'shotgun_calibrations':
      if (key.startsWith('cal_')) {
        CalibrationRecord.fromJson((value as Map).cast<String, dynamic>());
      } else if (key.startsWith('sessions_')) {
        for (final s in value as List) {
          CalibrationSession.fromJson((s as Map).cast<String, dynamic>());
        }
      } else {
        throw ArgumentError('unknown key $key');
      }
    case 'my_camps':
      if (key.isEmpty) throw ArgumentError('empty key');
      Campsite.fromJson((value as Map).cast<String, dynamic>());
    case 'camping_trips':
      if (key.isEmpty) throw ArgumentError('empty key');
      CampingTrip.fromJson((value as Map).cast<String, dynamic>());
    case 'hunting_spots':
      if (key.isEmpty) throw ArgumentError('empty key');
      final spot = HuntingSpot.fromJson((value as Map).cast<String, dynamic>());
      if (key != spot.id) {
        throw ArgumentError('hunting spot key does not match its id');
      }
      if (spot.standPoiId.trim().isEmpty) {
        throw ArgumentError('hunting spot has no stand');
      }
    default:
      throw ArgumentError('unknown keyed domain $domainId');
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
      case 'settings/hike_calorie_body_weight_kg':
        return value is num &&
            value.isFinite &&
            value >= HikeCalorieProfile.minBodyWeightKg &&
            value <= HikeCalorieProfile.maxBodyWeightKg;
      case 'settings/hike_calorie_pack_weight_kg':
        return value is num &&
            value.isFinite &&
            value >= 0.0 &&
            value <= HikeCalorieProfile.maxPackWeightKg;
      case 'settings/hike_calorie_terrain':
        return inNames(HikeTerrain.values);
      case 'settings/gps_hud_visible':
      case 'settings/gps_hud_collapsed':
      case 'settings/low_power_mode':
      case 'settings/contour_lines_enabled':
      case 'settings/shaded_relief_enabled':
      case 'settings/slope_angle_enabled':
      case 'settings/naip_imagery_enabled':
      case 'settings/rain_radar_enabled':
        return value is bool;
      case 'settings/thermals_display_mode':
        return inNames(ThermalDisplayMode.values);
      case 'profiles/active_index':
        return value is String && (int.tryParse(value) ?? -1) >= 0;
      case 'gpx_routes/active_route_id':
        return value is String && value.isNotEmpty;
      case 'waypoint_prefs/recent_types':
        return value is String &&
            (jsonDecode(value) as List).every((e) => e is String);
      case 'pattern_prefs/hidden_circles':
        return value is List && value.every((e) => e is String);
      case 'file/${StarFinderPrefsStore.fileName}':
        if (value is! Map) return false;
        final m = value.cast<String, dynamic>();
        final detail = m['detail'];
        if (detail is! String ||
            !SkyDetailLevel.values.any((d) => d.name == detail)) {
          return false;
        }
        final custom = m['customMagnitudeLimit'];
        if (custom != null &&
            (custom is! num ||
                !custom.isFinite ||
                custom < StarFinderPrefs.minMagnitudeLimit ||
                custom > StarFinderPrefs.maxMagnitudeLimit)) {
          return false;
        }
        final layers = m['layers'];
        if (layers is! Map || !layers.values.every((v) => v is bool)) {
          return false;
        }
        final cameraOn = m['cameraOn'];
        if (cameraOn != null && cameraOn is! bool) return false;
        if (m['nightMode'] is! bool) return false;
        StarFinderPrefs.fromJson(m);
        return true;
    }
  } catch (_) {
    return false;
  }
  return false;
}
