import 'dart:ui';

/// What a Star Finder label belongs to. Placement priority follows this order:
/// solar-system bodies (Sun, Moon, planets) and the ISS first, then named
/// stars (brightest first), then constellation names.
enum SkyLabelKind { body, star, constellation }

/// A label that wants to be drawn near [anchor] (the object's screen point).
class SkyLabelRequest {
  /// Caller-defined identifier, returned with the placed rectangle.
  final Object id;
  final SkyLabelKind kind;
  final Offset anchor;

  /// Measured size of the label text.
  final Size size;

  /// Radius of the drawn marker around [anchor]; labels are offset past it.
  final double markerRadius;

  /// Visual magnitude (lower is brighter). Used to order stars.
  final double magnitude;

  const SkyLabelRequest({
    required this.id,
    required this.kind,
    required this.anchor,
    required this.size,
    this.markerRadius = 3.0,
    this.magnitude = 0.0,
  });
}

/// Where [request]'s label ended up.
class PlacedSkyLabel {
  final SkyLabelRequest request;
  final Rect rect;
  const PlacedSkyLabel(this.request, this.rect);
}

int _kindRank(SkyLabelKind k) {
  switch (k) {
    case SkyLabelKind.body:
      return 0;
    case SkyLabelKind.star:
      return 1;
    case SkyLabelKind.constellation:
      return 2;
  }
}

/// Orders label requests by placement priority: bodies/ISS, then stars by
/// brightness, then constellation names. Ties keep the input order.
List<SkyLabelRequest> sortSkyLabelsByPriority(List<SkyLabelRequest> labels) {
  final indexed = [for (var i = 0; i < labels.length; i++) (i, labels[i])];
  indexed.sort((a, b) {
    final ra = _kindRank(a.$2.kind);
    final rb = _kindRank(b.$2.kind);
    if (ra != rb) return ra.compareTo(rb);
    if (a.$2.kind == SkyLabelKind.star) {
      final m = a.$2.magnitude.compareTo(b.$2.magnitude);
      if (m != 0) return m;
    }
    return a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// Top and bottom exclusion zones for the Star Finder overlay controls.
///
/// Top: status bar inset + 8 px margin + 38 px back / header pill / eye row.
/// Bottom: home-indicator inset + 12 px margin + ~56 px toolbar, plus the
/// selected-object card when one is showing.
List<Rect> starFinderExclusionZones({
  required Size screenSize,
  required double topInset,
  required double bottomInset,
  bool selectionCardVisible = false,
  bool cameraNoteVisible = false,
}) {
  const gap = 6.0;
  var topBottom = topInset + 8.0 + 38.0 + gap;
  if (cameraNoteVisible) {
    // Status note pill sits at topInset + 58 and is about 28 px tall.
    topBottom = topInset + 58.0 + 28.0 + gap;
  }
  const toolbarHeight = 56.0;
  const cardHeight = 150.0;
  var bottomHeight = bottomInset + 12.0 + toolbarHeight + gap;
  if (selectionCardVisible) bottomHeight += cardHeight + 8.0;
  return [
    Rect.fromLTRB(0, 0, screenSize.width, topBottom),
    Rect.fromLTRB(
      0,
      screenSize.height - bottomHeight,
      screenSize.width,
      screenSize.height,
    ),
  ];
}

bool _insideBounds(Rect r, Rect bounds) =>
    r.left >= bounds.left - 0.01 &&
    r.top >= bounds.top - 0.01 &&
    r.right <= bounds.right + 0.01 &&
    r.bottom <= bounds.bottom + 0.01;

Rect _shiftInside(Rect r, Rect bounds) {
  var dx = 0.0;
  var dy = 0.0;
  if (r.left < bounds.left) dx = bounds.left - r.left;
  if (r.right + dx > bounds.right) dx = bounds.right - r.right;
  if (r.top < bounds.top) dy = bounds.top - r.top;
  if (r.bottom + dy > bounds.bottom) dy = bounds.bottom - r.bottom;
  return r.shift(Offset(dx, dy));
}

/// Greedy label placement with collision avoidance.
///
/// Labels are placed in priority order ([sortSkyLabelsByPriority]). For each
/// label the candidate positions are tried in order: constellation names try
/// centred on the anchor first; every label then tries right, left, above and
/// below the marker. The first candidate that lies fully inside [screenSize]
/// (inset by [edgePadding]), avoids every rectangle in [exclusionZones] and
/// does not overlap an already placed label (plus [spacing]) is used.
/// Constellation names that would run off the screen are shifted inward
/// instead of being clipped, but are hidden when their anchor is within
/// [constellationEdgeHideDistance] of (or beyond) a screen edge. A label with
/// no free candidate is skipped (not drawn).
///
/// The returned rectangles are the final drawn positions and should be used
/// for label tap hit-testing.
List<PlacedSkyLabel> placeSkyLabels({
  required List<SkyLabelRequest> labels,
  required Size screenSize,
  List<Rect> exclusionZones = const [],
  double edgePadding = 4.0,
  double spacing = 3.0,
  double markerGap = 4.0,
  double constellationEdgeHideDistance = 10.0,
}) {
  final bounds = Rect.fromLTRB(
    edgePadding,
    edgePadding,
    screenSize.width - edgePadding,
    screenSize.height - edgePadding,
  );
  final placed = <PlacedSkyLabel>[];
  final occupied = <Rect>[];

  bool blocked(Rect r) {
    final padded = r.inflate(spacing / 2);
    for (final z in exclusionZones) {
      if (padded.overlaps(z)) return true;
    }
    for (final o in occupied) {
      if (padded.overlaps(o.inflate(spacing / 2))) return true;
    }
    return false;
  }

  for (final label in sortSkyLabelsByPriority(labels)) {
    final w = label.size.width;
    final h = label.size.height;
    if (w <= 0 || h <= 0) continue;
    if (w > bounds.width || h > bounds.height) continue;
    final a = label.anchor;
    final isConstellation = label.kind == SkyLabelKind.constellation;

    if (isConstellation) {
      final m = constellationEdgeHideDistance;
      if (a.dx < m ||
          a.dy < m ||
          a.dx > screenSize.width - m ||
          a.dy > screenSize.height - m) {
        continue;
      }
      // Anchor hidden behind the header or toolbar: don't show a stray name.
      if (exclusionZones.any((z) => z.contains(a))) continue;
    }

    final d = label.markerRadius + markerGap;
    final candidates = <Rect>[
      if (isConstellation) Rect.fromCenter(center: a, width: w, height: h),
      Rect.fromLTWH(a.dx + d, a.dy - h / 2, w, h),
      Rect.fromLTWH(a.dx - d - w, a.dy - h / 2, w, h),
      Rect.fromLTWH(a.dx - w / 2, a.dy - d - h, w, h),
      Rect.fromLTWH(a.dx - w / 2, a.dy + d, w, h),
    ];

    Rect? chosen;
    for (var rect in candidates) {
      if (isConstellation) {
        rect = _shiftInside(rect, bounds);
        // Push the name out of a top/bottom exclusion zone it overlaps.
        for (final z in exclusionZones) {
          if (!rect.inflate(spacing / 2).overlaps(z)) continue;
          final zoneIsTop = z.center.dy < screenSize.height / 2;
          rect = zoneIsTop
              ? rect.shift(Offset(0, z.bottom + spacing - rect.top))
              : rect.shift(Offset(0, z.top - spacing - rect.bottom));
        }
        rect = _shiftInside(rect, bounds);
        // Keep the name reasonably near its anchor after shifting.
        if ((rect.center - a).distance > w / 2 + h / 2 + 40.0) continue;
      } else if (!_insideBounds(rect, bounds)) {
        continue;
      }
      if (!_insideBounds(rect, bounds)) continue;
      if (blocked(rect)) continue;
      chosen = rect;
      break;
    }
    if (chosen == null) continue;
    placed.add(PlacedSkyLabel(label, chosen));
    occupied.add(chosen);
  }
  return placed;
}
