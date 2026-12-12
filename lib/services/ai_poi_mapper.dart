import '../models/plant_result.dart';
import '../models/poi.dart';
import '../models/track_result.dart';
import 'plant_safety_service.dart';

/// A coordinate pair chosen for an AI-identification waypoint.
class AiPinLocation {
  final double latitude;
  final double longitude;

  /// True when the sighting had no GPS fix and the map center was used.
  final bool isMapCenter;

  const AiPinLocation(
    this.latitude,
    this.longitude, {
    required this.isMapCenter,
  });
}

/// Pure conversion of AI identification results into waypoint [Poi]s.
///
/// Kept free of Flutter/Mapbox so it is fully unit-testable; the screens
/// only call these and save the result.
class AiPoiMapper {
  const AiPoiMapper._();

  /// The sighting's own GPS fix when it has one, otherwise the map center.
  /// Null when neither is available.
  static AiPinLocation? resolveLocation({
    double? sightingLat,
    double? sightingLon,
    double? mapCenterLat,
    double? mapCenterLon,
  }) {
    if (sightingLat != null && sightingLon != null) {
      return AiPinLocation(sightingLat, sightingLon, isMapCenter: false);
    }
    if (mapCenterLat != null && mapCenterLon != null) {
      return AiPinLocation(mapCenterLat, mapCenterLon, isMapCenter: true);
    }
    return null;
  }

  /// Whether [result] has a species to pin.
  static bool canPinPlant(PlantResult result) => result.topPrediction != null;

  /// Whether [result] has a species to pin.
  static bool canPinTrack(TrackResult result) => result.topDetection != null;

  /// Waypoint for the top plant prediction. Returns null if nothing was
  /// identified.
  static Poi? fromPlant(
    PlantResult result, {
    required AiPinLocation location,
    required String id,
    required DateTime now,
    String? hikeId,
    String? photoPath,
  }) {
    final top = result.topPrediction;
    if (top == null) return null;
    final scientific = PlantResult.formatSpeciesName(top.className);
    final common = top.commonName?.trim();
    final name = (common != null && common.isNotEmpty) ? common : scientific;
    final hazard = PlantSafetyService.checkCandidates([
      for (final p in result.predictions)
        (scientificName: p.className, commonName: p.commonName),
    ]);

    final lines = <String>[
      'AI ID: Plant (${result.partLabel}) · ${_pct(top.displayScore)} confidence',
      if (name != scientific) 'Scientific name: $scientific',
      if (hazard != null)
        hazard.candidateIndex == 0
            ? 'Caution: ${hazard.hazard.name} (${hazard.hazard.severity.label.toLowerCase()})'
            : 'Caution: possible ${hazard.hazard.name} among candidates',
      if (location.isMapCenter) 'Location: map center (photo had no GPS)',
      'AI identification can be wrong. Verify in person.',
    ];

    return Poi(
      id: id,
      typeId: hazard != null ? 'hazard' : 'food_plot',
      name: name,
      latitude: location.latitude,
      longitude: location.longitude,
      timestamp: now,
      note: lines.join('\n'),
      hikeId: hikeId,
      photoPath: photoPath,
    );
  }

  /// Waypoint for the top animal photo / footprint / scat detection.
  /// Returns null if nothing was identified.
  static Poi? fromTrack(
    TrackResult result, {
    required AiPinLocation location,
    required String id,
    required DateTime now,
    String? hikeId,
    String? photoPath,
  }) {
    final top = result.topDetection;
    if (top == null) return null;
    final formatted = TrackResult.formatSpeciesName(top.className);
    final (common, scientific) = splitSpeciesName(formatted);

    final lines = <String>[
      'AI ID: ${result.traceLabel} · ${_pct(top.confidence)} confidence',
      if (scientific != null) 'Scientific name: $scientific',
      if (location.isMapCenter) 'Location: map center (photo had no GPS)',
      'AI identification can be wrong. Verify in person.',
    ];

    return Poi(
      id: id,
      typeId: trackTypeId(result.traceType, formatted),
      name: common,
      latitude: location.latitude,
      longitude: location.longitude,
      timestamp: now,
      note: lines.join('\n'),
      hikeId: hikeId,
      photoPath: photoPath,
    );
  }

  /// Splits "Common (Scientific)" into its parts; other names are returned
  /// whole with a null scientific part.
  static (String, String?) splitSpeciesName(String name) {
    final match = RegExp(r'^(.*?)\s*\(([^)]*)\)\s*$').firstMatch(name);
    if (match == null) return (name.trim(), null);
    final common = match.group(1)!.trim();
    final scientific = match.group(2)!.trim();
    if (common.isEmpty) return (scientific, null);
    return (common, scientific.isEmpty ? null : scientific);
  }

  /// Waypoint icon for an animal result: footprint → Track, scat → Scat,
  /// animal photo → the species icon when the catalogue has one, else Photo.
  static String trackTypeId(TraceType type, String speciesName) {
    switch (type) {
      case TraceType.footprint:
        return 'track';
      case TraceType.feces:
        return 'scat';
      case TraceType.animal:
        return speciesTypeId(speciesName) ?? 'photo';
    }
  }

  /// Keyword → waypoint id for species with their own catalogue icon.
  /// Checked in order, so more specific keywords come first.
  static const List<(String, String)> _speciesKeywords = [
    ('mule deer', 'mule_deer'),
    ('black tailed deer', 'mule_deer'),
    ('odocoileus hemionus', 'mule_deer'),
    ('white tailed deer', 'whitetail'),
    ('whitetail', 'whitetail'),
    ('odocoileus virginianus', 'whitetail'),
    ('moose', 'moose'),
    ('alces', 'moose'),
    ('elk', 'elk'),
    ('wapiti', 'elk'),
    ('cervus canadensis', 'elk'),
    ('caribou', 'caribou'),
    ('reindeer', 'caribou'),
    ('pronghorn', 'antelope'),
    ('antelope', 'antelope'),
    ('bighorn', 'sheep'),
    ('dall sheep', 'sheep'),
    ('ovis', 'sheep'),
    ('bear', 'bear'),
    ('ursus', 'bear'),
    ('coyote', 'coyote'),
    ('wolf', 'coyote'),
    ('canis', 'coyote'),
    ('bobcat', 'bobcat'),
    ('lynx', 'bobcat'),
    ('wild turkey', 'turkey'),
    ('turkey', 'turkey'),
    ('meleagris', 'turkey'),
    ('grouse', 'grouse'),
    ('goose', 'goose'),
    ('branta', 'goose'),
    ('duck', 'duck'),
    ('mallard', 'duck'),
    ('teal', 'duck'),
    ('anas', 'duck'),
    ('feral hog', 'hog'),
    ('wild boar', 'hog'),
    ('sus scrofa', 'hog'),
    ('deer', 'whitetail'),
  ];

  /// Catalogue waypoint id for [speciesName], or null if none fits.
  static String? speciesTypeId(String speciesName) {
    final padded =
        ' ${speciesName.toLowerCase().replaceAll(RegExp(r'[^a-z]+'), ' ').trim()} ';
    for (final (keyword, id) in _speciesKeywords) {
      if (padded.contains(' $keyword ')) return id;
    }
    return null;
  }

  static String _pct(double score) =>
      '${(score.clamp(0.0, 1.0) * 100).round()}%';
}
