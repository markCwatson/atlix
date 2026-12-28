import 'package:flutter/foundation.dart';

import '../../models/gpx_route.dart';
import 'route_edit_geometry.dart';

/// Step of a route edit session.
enum RouteEditStep {
  /// Not editing.
  idle,

  /// Waiting for the user to tap a segment (to split) or a vertex (to move).
  pickSegment,

  /// A segment A-B is selected; the next map tap places C.
  placePoint,

  /// A vertex is selected; drag it or tap the map to move it.
  moveVertex,
}

/// State of editing one saved route by splitting segments and moving vertices.
///
/// The draft lives here until [takeSave] hands it back to be stored; the
/// saved route is untouched until then, so [cancel] simply drops the draft.
class RouteEditController extends ChangeNotifier {
  RouteEditStep _step = RouteEditStep.idle;
  GpxRoute? _original;
  GpxRoute? _draft;
  GpxRoute? _dragOrigin;
  RouteLeg? _selected;
  RouteVertex? _selectedVertex;

  /// Draft snapshots before each committed edit (split or move), newest last.
  final List<({GpxRoute draft, int splits, int moves})> _undo = [];
  int _splits = 0;
  int _moves = 0;

  RouteEditStep get step => _step;
  bool get active => _step != RouteEditStep.idle;

  /// The route as it was when editing started.
  GpxRoute? get original => _original;

  /// The route as edited so far (includes live drag preview while dragging).
  GpxRoute? get draft => _draft;

  String? get routeId => _original?.id;

  /// The selected leg A-B while [step] is [RouteEditStep.placePoint].
  RouteLeg? get selected => _selected;

  /// The selected vertex while [step] is [RouteEditStep.moveVertex].
  RouteVertex? get selectedVertex => _selectedVertex;

  /// Whether a vertex drag preview is currently in progress.
  bool get isDraggingVertex => _dragOrigin != null;

  /// Splits made in this session (after undos).
  int get splits => _splits;

  /// Vertex moves made in this session (after undos).
  int get moves => _moves;

  /// Total committed edits (splits + moves) in this session.
  int get changes => _splits + _moves;

  bool get canUndo => _undo.isNotEmpty;

  /// The draft differs from the route as it was when editing started.
  bool get hasChanges => _undo.isNotEmpty;

  /// Starts editing [route]. With [segment] or [vertex] provided, that item
  /// starts selected.
  void start(GpxRoute route, {RouteLeg? segment, RouteVertex? vertex}) {
    _original = route;
    _draft = route;
    _dragOrigin = null;
    _undo.clear();
    _splits = 0;
    _moves = 0;
    _selected = null;
    _selectedVertex = null;
    _step = RouteEditStep.pickSegment;
    if (vertex != null &&
        RouteEditGeometry.vertexPoint(route, vertex) != null) {
      _selectedVertex = vertex;
      _step = RouteEditStep.moveVertex;
    } else if (segment != null &&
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
    if (_dragOrigin != null) {
      _draft = _dragOrigin;
      _dragOrigin = null;
    }
    _selectedVertex = null;
    _selected = leg;
    _step = RouteEditStep.placePoint;
    notifyListeners();
    return true;
  }

  /// Selects [vertex] to move. Returns false when the vertex does not exist.
  bool selectVertex(RouteVertex vertex) {
    final d = _draft;
    if (!active || d == null) return false;
    if (RouteEditGeometry.vertexPoint(d, vertex) == null) return false;
    if (_dragOrigin != null) {
      _draft = _dragOrigin;
      _dragOrigin = null;
    }
    _selected = null;
    _selectedVertex = vertex;
    _step = RouteEditStep.moveVertex;
    notifyListeners();
    return true;
  }

  /// Goes back to picking a segment or vertex without changing the route.
  void clearSelection() {
    if (_step != RouteEditStep.placePoint &&
        _step != RouteEditStep.moveVertex) {
      return;
    }
    if (_dragOrigin != null) {
      _draft = _dragOrigin;
      _dragOrigin = null;
    }
    _selected = null;
    _selectedVertex = null;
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
    _undo.add((draft: d, splits: _splits, moves: _moves));
    _draft = next;
    _splits++;
    _selected = null;
    _step = RouteEditStep.pickSegment;
    notifyListeners();
    return true;
  }

  /// Updates the selected vertex's position live during a drag without
  /// pushing an undo entry until [commitMoveVertex] is called.
  bool previewMoveVertex(double lat, double lon) {
    final d = _draft;
    final v = _selectedVertex;
    if (_step != RouteEditStep.moveVertex || d == null || v == null) {
      return false;
    }
    _dragOrigin ??= d;
    final next = RouteEditGeometry.moveVertex(d, v, lat: lat, lon: lon);
    if (identical(next, d)) return false;
    _draft = next;
    notifyListeners();
    return true;
  }

  /// Commits moving the selected vertex to ([lat], [lon]) as one undoable
  /// edit. Works for both tap-to-move and the end of a live drag.
  bool commitMoveVertex(double lat, double lon, {double? elevationMeters}) {
    final d = _draft;
    final v = _selectedVertex;
    if (_step != RouteEditStep.moveVertex || d == null || v == null) {
      return false;
    }
    final origin = _dragOrigin ?? d;
    final next = RouteEditGeometry.moveVertex(
      origin,
      v,
      lat: lat,
      lon: lon,
      elevationMeters: elevationMeters,
    );
    final before = RouteEditGeometry.vertexPoint(origin, v);
    final after = RouteEditGeometry.vertexPoint(next, v);
    final unchanged =
        identical(next, origin) ||
        (before != null &&
            after != null &&
            before.lat == after.lat &&
            before.lon == after.lon);
    if (unchanged) {
      // Dropped back where the drag started: discard the live preview so the
      // draft does not keep an uncommitted position, and record no edit.
      final changed = !identical(_draft, origin);
      _draft = origin;
      _dragOrigin = null;
      if (changed) notifyListeners();
      return false;
    }
    _undo.add((draft: origin, splits: _splits, moves: _moves));
    _draft = next;
    _dragOrigin = null;
    _moves++;
    _selectedVertex = null;
    _step = RouteEditStep.pickSegment;
    notifyListeners();
    return true;
  }

  /// Convenience alias for tap-to-move on the selected vertex.
  bool moveVertex(double lat, double lon, {double? elevationMeters}) =>
      commitMoveVertex(lat, lon, elevationMeters: elevationMeters);

  /// Discards an in-progress drag preview without changing the selection.
  void cancelVertexPreview() {
    if (_dragOrigin == null) return;
    _draft = _dragOrigin;
    _dragOrigin = null;
    notifyListeners();
  }

  /// Undoes the last split or vertex move. Returns false when empty.
  bool undo() {
    if (!active || _undo.isEmpty) return false;
    final prev = _undo.removeLast();
    _draft = prev.draft;
    _dragOrigin = null;
    _splits = prev.splits;
    _moves = prev.moves;
    _selected = null;
    _selectedVertex = null;
    _step = RouteEditStep.pickSegment;
    notifyListeners();
    return true;
  }

  /// Ends editing and returns the edited route to store, or null when
  /// nothing changed.
  GpxRoute? takeSave() {
    if (!active) return null;
    final current = _dragOrigin ?? _draft;
    final result = hasChanges ? current : null;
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
    _dragOrigin = null;
    _selected = null;
    _selectedVertex = null;
    _undo.clear();
    _splits = 0;
    _moves = 0;
    notifyListeners();
  }

  /// Instruction shown at the current step.
  String get instruction {
    switch (_step) {
      case RouteEditStep.idle:
        return '';
      case RouteEditStep.pickSegment:
        return changes > 0
            ? 'Tap another segment or point, or Save'
            : 'Tap a segment to split it, or a point to move it';
      case RouteEditStep.placePoint:
        return 'Tap the map to place the new point';
      case RouteEditStep.moveVertex:
        return 'Drag the point or tap the map to move it';
    }
  }

  /// Short explanation of how editing works, always shown while editing.
  static const hint =
      'Tap a line (A-B) to insert a point C, or tap a dot to drag it and move '
      'its connected lines.';
}
