import 'waypoint_type_data.dart';

/// One selectable waypoint type (icon + label) in the Add Waypoint sheet.
class WaypointType {
  final String id;
  final String label;
  final String keywords;

  const WaypointType({
    required this.id,
    required this.label,
    required this.keywords,
  });

  /// SVG glyph bundled with the app (black artwork, tinted at draw time).
  String get asset => 'assets/icons/waypoints/$id.svg';

  /// True when every whitespace separated token of [query] appears in the
  /// label or keywords (case-insensitive). An empty query matches everything.
  bool matches(String query) {
    final tokens = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty);
    final haystack = '${label.toLowerCase()} ${keywords.toLowerCase()}';
    return tokens.every(haystack.contains);
  }
}

/// The waypoint type catalogue.
class WaypointTypes {
  WaypointTypes._();

  static const String defaultId = 'location';

  /// Shown in "Recently Used" until the user has saved enough waypoints.
  static const List<String> defaultRecentIds = [
    'location',
    'tree_stand',
    'trail_camera',
    'camp',
  ];

  /// Location first, then every other type alphabetically by label.
  static final List<WaypointType> all = _build();

  static final Map<String, WaypointType> _byId = {for (final t in all) t.id: t};

  static List<WaypointType> _build() {
    final list = [
      for (final (id, label, keywords) in kWaypointTypeData)
        WaypointType(id: id, label: label, keywords: keywords),
    ];
    list.sort((a, b) {
      if (a.id == defaultId) return -1;
      if (b.id == defaultId) return 1;
      return a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
    return List.unmodifiable(list);
  }

  static bool isKnown(String? id) => id != null && _byId.containsKey(id);

  /// Looks a type up by id; unknown or missing ids fall back to Location.
  static WaypointType byId(String? id) => _byId[id] ?? _byId[defaultId]!;

  /// Types matching [query], keeping catalogue order.
  static List<WaypointType> search(String query) =>
      all.where((t) => t.matches(query)).toList();

  /// Maps the pre-catalogue pin types (the old `PoiType` enum names) to ids.
  static String idForLegacy(String? legacyName) => switch (legacyName) {
    'campsite' => 'camp',
    'treeStand' => 'tree_stand',
    'trailCam' => 'trail_camera',
    'waterSource' => 'water',
    'foodPlot' => 'food_plot',
    'parking' => 'parking',
    _ => defaultId,
  };

  /// Legacy enum name that best matches [id], written alongside the new id so
  /// older app versions can still read the stored pins.
  static String legacyNameFor(String id) => switch (id) {
    'camp' || 'cabin' => 'campsite',
    'tree_stand' || 'stand' => 'treeStand',
    'trail_camera' => 'trailCam',
    'water' => 'waterSource',
    'food_plot' || 'feeder' => 'foodPlot',
    'parking' => 'parking',
    _ => 'custom',
  };

  /// Default waypoint name, e.g. "Waypoint 12/07/26 21:48".
  static String defaultName(DateTime now) {
    String two(int v) => v.toString().padLeft(2, '0');
    return 'Waypoint ${two(now.month)}/${two(now.day)}/${two(now.year % 100)} '
        '${two(now.hour)}:${two(now.minute)}';
  }

  /// Credit line for the open icon sets used by the catalogue.
  static String get iconCredits =>
      'Icons by ${kGameIconsAuthors.join(', ')} from game-icons.net '
      '(CC BY 3.0, creativecommons.org/licenses/by/3.0), plus Phosphor Icons '
      'and Tabler Icons (MIT License).';
}
