import 'package:flutter/material.dart';

/// Waypoint icon colours offered in the Add / Edit Waypoint sheet: vibrant,
/// high-contrast colours that read well on satellite and topo maps.
class WaypointColors {
  WaypointColors._();

  /// Atlix's original orange pin colour, used when a waypoint has no colour.
  static const Color defaultColor = Color(0xFFEF6C00);

  /// Swatches in display order (the first is the default orange).
  static const List<Color> palette = [
    defaultColor,
    Color(0xFFE64A19), // red-orange
    Color(0xFFD50000), // red
    Color(0xFFFFC400), // amber
    Color(0xFF8BC34A), // lime
    Color(0xFF2E7D32), // forest green
    Color(0xFF00897B), // teal
    Color(0xFF5CF2F2), // aqua
    Color(0xFF2962FF), // blue
    Color(0xFF7B1FA2), // purple
    Color(0xFFE91E63), // pink
    Color(0xFF795548), // brown
    Color(0xFF111111), // black
    Color(0xFFFFFFFF), // white
  ];

  /// "#RRGGBB" (upper case) for [c].
  static String toHex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  /// Parses "#RRGGBB" / "RRGGBB" (or "#AARRGGBB"); null when invalid.
  static Color? tryParse(String? hex) {
    if (hex == null) return null;
    var h = hex.trim().replaceFirst('#', '');
    if (h.length == 6) h = 'FF$h';
    if (h.length != 8) return null;
    final v = int.tryParse(h, radix: 16);
    return v == null ? null : Color(v);
  }

  /// Normalised "#RRGGBB" for [hex], or null when it is missing or invalid.
  static String? normalize(String? hex) {
    final c = tryParse(hex);
    return c == null ? null : toHex(c);
  }

  /// The colour for a stored hex value, falling back to [defaultColor].
  static Color resolve(String? hex) => tryParse(hex) ?? defaultColor;

  /// True for light colours (white, aqua, amber) that need a dark glyph.
  static bool isLight(Color c) => c.computeLuminance() > 0.5;

  /// Glyph colour drawn on top of [background]: white, or near-black on
  /// light colours so the icon stays readable.
  static Color glyphOn(Color background) =>
      isLight(background) ? const Color(0xFF1C1C1E) : Colors.white;
}
