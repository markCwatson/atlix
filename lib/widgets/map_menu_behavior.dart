/// Whether tapping a map menu entry collapses its menu right away.
///
/// Entries that act on the map itself (My Location, Measure, 3D Terrain)
/// collapse the menu so the map is clear. Entries that open a screen or a
/// sheet keep the menu open, so coming back with Back or Close returns to
/// the same open menu. When a choice inside that screen or sheet then acts
/// on the map (Show on map, Pick on map, turning a layer on), the map
/// collapses the menu at that point instead.
const Map<String, bool> kMapMenuCollapsesOnTap = <String, bool>{
  // Tools (left).
  'ballistics': false,
  'firearms': false,
  'weather': false,
  'best-stands': false,
  'night-sky': false,
  'camping': false,
  'hikes': false,
  'field-manual': false,
  'identify': false,
  // Map Controls (right).
  'settings': false,
  'offline-maps': false,
  'layers': false,
  'measure': true,
  'terrain': true,
  'compass': false,
  'my-location': true,
  'shooter': false,
};

/// Whether the entry with [id] collapses its menu on tap. Unknown entries
/// collapse, which is the safe default for anything that touches the map.
bool mapMenuCollapsesOnTap(String id) => kMapMenuCollapsesOnTap[id] ?? true;
