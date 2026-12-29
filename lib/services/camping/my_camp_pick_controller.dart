import 'package:flutter/foundation.dart';

import '../../models/campsite.dart';

/// The (unsaved) contents of the My Camp editor, kept while the user moves
/// the camp's location on the map so nothing they typed is lost.
class MyCampDraft {
  final Campsite? existing;
  final String id;
  final String name;
  final String notes;
  final CampsiteType type;
  final int rating;
  final String? photoPath;
  final double lat;
  final double lon;
  final DateTime? createdAt;

  const MyCampDraft({
    required this.existing,
    required this.id,
    required this.name,
    required this.notes,
    required this.type,
    required this.rating,
    required this.photoPath,
    required this.lat,
    required this.lon,
    required this.createdAt,
  });

  /// A blank draft for a new camp at ([lat], [lon]).
  factory MyCampDraft.fresh({
    required String id,
    required double lat,
    required double lon,
    String name = '',
  }) => MyCampDraft(
    existing: null,
    id: id,
    name: name,
    notes: '',
    type: CampsiteType.primitiveDispersed,
    rating: 0,
    photoPath: null,
    lat: lat,
    lon: lon,
    createdAt: null,
  );

  /// A draft holding the saved values of [camp].
  factory MyCampDraft.fromCamp(Campsite camp) => MyCampDraft(
    existing: camp,
    id: camp.id,
    name: camp.name,
    notes: camp.notes ?? '',
    type: camp.type,
    rating: camp.rating ?? 0,
    photoPath: camp.photoPath,
    lat: camp.lat,
    lon: camp.lon,
    createdAt: camp.createdAt,
  );

  MyCampDraft movedTo(double lat, double lon) => MyCampDraft(
    existing: existing,
    id: id,
    name: name,
    notes: notes,
    type: type,
    rating: rating,
    photoPath: photoPath,
    lat: lat,
    lon: lon,
    createdAt: createdAt,
  );

  bool get isNew => existing == null;
}

/// A pending "pick the camp spot on the map" request.
class MyCampPickRequest {
  /// Editor contents to reopen once a spot is chosen (or the pick is
  /// cancelled). Null when adding a new camp, whose editor opens blank.
  final MyCampDraft? draft;

  /// Where the map should start (crosshair) when the pick begins.
  final double startLat;
  final double startLon;

  /// True when the pick was started from the My Camps list, so cancelling
  /// goes back to that list.
  final bool returnToList;

  const MyCampPickRequest({
    required this.draft,
    required this.startLat,
    required this.startLon,
    required this.returnToList,
  });

  bool get isNewCamp => draft == null || draft!.isNew;
}

/// Coordinates "pick the camp spot on the map" between the My Camps list /
/// editor and the map screen, like [AiPlacementController] does for
/// identification waypoints. The map shows a centre crosshair and a banner
/// while [active]; nothing is saved until the editor's Save Camp.
class MyCampPickController extends ChangeNotifier {
  MyCampPickController();

  static final MyCampPickController instance = MyCampPickController();

  MyCampPickRequest? _request;

  MyCampPickRequest? get request => _request;
  bool get active => _request != null;

  void begin(MyCampPickRequest request) {
    _request = request;
    notifyListeners();
  }

  /// Ends pick mode and returns the request that was active (null if none).
  MyCampPickRequest? finish() {
    final r = _request;
    if (r == null) return null;
    _request = null;
    notifyListeners();
    return r;
  }
}

/// What the My Camp editor sheet closed with.
class MyCampEditorResult {
  /// The camp to save, or null when the user asked to change the location.
  final Campsite? camp;

  /// The editor contents, used to reopen it after moving the location.
  final MyCampDraft draft;

  final bool changeLocation;

  const MyCampEditorResult.saved(Campsite this.camp, this.draft)
    : changeLocation = false;

  const MyCampEditorResult.changeLocation(this.draft)
    : camp = null,
      changeLocation = true;
}
