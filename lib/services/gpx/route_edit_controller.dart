import 'package:flutter/foundation.dart';

import '../../models/gpx_route.dart';
import 'route_edit_geometry.dart';

/// Step of a route edit session.
enum RouteEditStep {
  /// Not editing.
  idle,

  /// Waiting for the user to tap a segment: "Tap a segment to split it".
  pickSegment,

  /// A segment A-B is selected; the next map tap places C:
  /// "Tap the map to place the new point".
  placePoint,
}

/// State of editing one saved route by splitting segments.
///
/// The draft lives here until [takeSave] hands it back to be stored; the
/// saved route is untouched until then, so [cancel] simply drops the draft.
class RouteEditController extends ChangeNotifier {
  RouteEditStep _step = RouteEditStep.idle;
  GpxRoute? _original;
  GpxRoute? _draft;
  RouteLeg? _selected;

  /// Drafts before each split, newest last.
  final List<GpxRoute> _undo = [];
  int _splits = 0;

  RouteEditStep get step => _step;
  bool get active => _step != RouteEditStep.idle;

  /// The route as it was when editing started.
  GpxRoute? get original => _original;

  /// The route as edited so far (the original until the first split).
  GpxRoute? get draft => _draft;

  String? get routeId => _original?.id;

  /// The selected leg A-B while [step] is [RouteEditStep.placePoint].
  RouteLeg? get selected => _selected;

  /// Splits made in this session (after undos).
  int get splits => _splits;

  bool get canUndo => _undo.isNotEmpty;

  /// The draft differs from the route as it was when editing started.
  bool get hasChanges => _splits > 0;

  /// Starts editing [route]. With [segment] (a segment tapped on the map)
  /// that leg starts selected, ready for the new point.
  void start(GpxRoute route, {RouteLeg? segment}) {
    _original = route;
    _draft = route;
    _undo.clear();
    _splits = 0;
    _selected = null;
    _step = RouteEditStep.pickSegment;
    if (segment != null &&
        RouteEditGeometry.legEnds(route, segment) != null) {
      _selected = segment;
      _step = RouteEditStep.placePoint;
    }
    notifyListeners();
  }

  /// Selects [leg] to split. Returns false when the leg does not exist.
  bool selectLeg(RouteLeg leg) {
    final d = _draft;
    if (!active || d == null) return false;
    if (RouteEditGeometry.legEnds(d, leg) == null) return false;
    _selected = leg;
    _step = RouteEditStep.placePoint;
    notifyListeners();
    return true;
  }

  /// Goes back to picking a segment without changing the route.
  void clearSelection() {
    if (_step != RouteEditStep.placePoint) return;
    _selected = null;
    _step = RouteEditStep.pickSegment;
    notifyListeners();
  }

  /// Places the new vertex C at ([lat], [lon]) on the selected leg, turning
  /// A-B into A-C-B. Returns false when no leg is selected.
  bool placePoint(double lat, double lon, {double? elevationMeters}) {
    final d = _draft;
    final leg = _selected;
    if (_step != RouteEditStep.placePoint || d == null || leg == null) {
      return false;
    }
    final next = RouteEditGeometry.splitLeg(
      d,
      leg,
      lat: lat,
      lon: lon,
      elevationMeters: elevationMeters,
    );
    if (identical(next, d)) return false;
    _undo.add(d);
    _draft = next;
    _splits++;
    _selected = null;
    _step = RouteEditStep.pickSegment;
    notifyListeners();
    return true;
  }

  /// Undoes the last split. Returns false when there is nothing to undo.
  bool undo() {
    if (!active || _undo.isEmpty) return false;
    _draft = _undo.removeLast();
    _splits--;
    _selected = null;
    _step = RouteEditStep.pickSegment;
    notifyListeners();
    return true;
  }

  /// Ends editing and returns the edited route to store, or null when
  /// nothing changed.
  GpxRoute? takeSave() {
    if (!active) return null;
    final result = hasChanges ? _draft : null;
    _reset();
    return result;
  }

  /// Ends editing and discards the draft.
  void cancel() {
    if (!active) return;
    _reset();
  }

  void _reset() {
    _step = RouteEditStep.idle;
    _original = null;
    _draft = null;
    _selected = null;
    _undo.clear();
    _splits = 0;
    notifyListeners();
  }

  /// Instruction shown at the current step.
  String get instruction {
    switch (_step) {
      case RouteEditStep.idle:
        return '';
      case RouteEditStep.pickSegment:
        return _splits > 0
            ? 'Point added. Tap another segment to split it, or Save'
            : 'Tap a segment to split it';
      case RouteEditStep.placePoint:
        return 'Tap the map to place the new point';
    }
  }

  /// Short explanation of how editing works, always shown while editing.
  static const hint =
      'Pick a line between two points (A and B), then tap where the new '
      'point C goes. The line becomes A-C-B.';
}
