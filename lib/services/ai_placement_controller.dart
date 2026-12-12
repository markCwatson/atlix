import 'package:flutter/foundation.dart';

import 'ai_poi_mapper.dart';
import '../models/poi.dart';

/// Builds the waypoint for a pending AI identification once its spot is known.
typedef AiPoiBuilder =
    Poi? Function(
      AiPinLocation location,
      String id,
      DateTime now, {
      String? hikeId,
      String? photoPath,
    });

/// An identification waiting for the user to pick where it goes on the map.
class AiPlacementRequest {
  /// Name shown in the placement banner (the waypoint's display name).
  final String label;

  /// Waypoint icon id, used for the preview pin.
  final String typeId;

  /// The identification photo, copied into waypoint storage on confirm so
  /// the saved waypoint keeps its own copy.
  final String? sourcePhotoPath;

  final AiPoiBuilder build;

  const AiPlacementRequest({
    required this.label,
    required this.typeId,
    required this.build,
    this.sourcePhotoPath,
  });
}

/// State of "pick a spot on the map" for an AI-identification waypoint.
///
/// Result screens start it, the map screen renders the banner and preview
/// pin from it and feeds taps into [setSpot]. Nothing is saved until the
/// user confirms.
class AiPlacementController extends ChangeNotifier {
  AiPlacementRequest? _request;
  (double, double)? _spot;

  AiPlacementRequest? get request => _request;

  /// The chosen spot as (lat, lon), or null until the user picks one.
  (double, double)? get spot => _spot;

  bool get active => _request != null;
  bool get hasSpot => _request != null && _spot != null;

  /// Starts placing [request]. A request already in progress is replaced.
  void begin(AiPlacementRequest request) {
    _request = request;
    _spot = null;
    notifyListeners();
  }

  /// Moves the preview pin. Ignored when nothing is being placed.
  void setSpot(double lat, double lon) {
    if (_request == null) return;
    _spot = (lat, lon);
    notifyListeners();
  }

  /// Leaves placement mode without saving anything.
  void cancel() {
    if (_request == null && _spot == null) return;
    _request = null;
    _spot = null;
    notifyListeners();
  }
}
