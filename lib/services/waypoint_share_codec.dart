import '../models/poi.dart';
import '../models/waypoint_types.dart';

/// A waypoint received from (or about to be sent as) a share link.
class SharedWaypoint {
  final double latitude;
  final double longitude;

  /// Name from the link, or null when the link had none.
  final String? name;

  /// Always a known [WaypointTypes] id (unknown icons map to the default).
  final String typeId;
  final String? note;

  const SharedWaypoint({
    required this.latitude,
    required this.longitude,
    required this.typeId,
    this.name,
    this.note,
  });

  WaypointType get waypointType => WaypointTypes.byId(typeId);

  /// Title for the preview sheet and the saved pin.
  String get displayName {
    final n = name?.trim();
    if (n != null && n.isNotEmpty) return n;
    return 'Shared ${waypointType.label}';
  }

  @override
  String toString() =>
      'SharedWaypoint($latitude, $longitude, $typeId, $name, $note)';
}

/// Encodes waypoints into `https://markcwatson.dev/atlix/pin?...` share links
/// and parses those links (and `atlix://pin?...`) back.
///
/// The link carries everything in the query, so no server or database is
/// involved: the web page renders the pin for people without Atlix, and
/// Universal Links / App Links open it in the app for people who have it.
class WaypointShareCodec {
  WaypointShareCodec._();

  static const int formatVersion = 1;
  static const String host = 'markcwatson.dev';
  static const String path = '/atlix/pin';
  static const String appScheme = 'atlix';

  /// Keeps links comfortably short for SMS / iMessage / chat apps.
  static const int maxUrlLength = 1800;
  static const int maxNameLength = 80;
  static const int maxNoteLength = 500;

  /// Length of the note excerpt in the share message text.
  static const int messageNoteLength = 140;

  static const String _ellipsis = '…';

  /// Builds the https share link for [poi].
  static Uri encodePoi(Poi poi) => encode(
    latitude: poi.latitude,
    longitude: poi.longitude,
    name: poi.displayName,
    typeId: poi.typeId,
    note: poi.note,
  );

  /// Builds the https share link. Coordinates are rounded to 6 decimals
  /// (about 10 cm); the name and note are trimmed and the note is shortened
  /// (with an ellipsis) so the whole link stays under [maxUrlLength].
  static Uri encode({
    required double latitude,
    required double longitude,
    String? name,
    String? typeId,
    String? note,
  }) {
    if (!isValidLatitude(latitude) || !isValidLongitude(longitude)) {
      throw ArgumentError('Coordinates out of range: $latitude, $longitude');
    }
    final cleanName = _truncate(_clean(name), maxNameLength);
    var cleanNote = _truncate(_clean(note), maxNoteLength);
    final icon = WaypointTypes.byId(typeId).id;

    Uri build(String? noteValue) => Uri(
      scheme: 'https',
      host: host,
      path: path,
      queryParameters: {
        'v': '$formatVersion',
        'lat': formatCoordinate(latitude),
        'lng': formatCoordinate(longitude),
        'name': ?cleanName,
        'icon': icon,
        'notes': ?noteValue,
      },
    );

    var uri = build(cleanNote);
    if (cleanNote != null && uri.toString().length > maxUrlLength) {
      // Binary search the longest note prefix that still fits.
      final runes = cleanNote.runes.toList();
      var lo = 0;
      var hi = runes.length;
      while (lo < hi) {
        final mid = (lo + hi + 1) ~/ 2;
        final candidate =
            '${String.fromCharCodes(runes.take(mid)).trimRight()}$_ellipsis';
        if (build(candidate).toString().length <= maxUrlLength) {
          lo = mid;
        } else {
          hi = mid - 1;
        }
      }
      cleanNote = lo == 0
          ? null
          : '${String.fromCharCodes(runes.take(lo)).trimRight()}$_ellipsis';
      uri = build(cleanNote);
    }
    return uri;
  }

  /// The same link with the `atlix://pin` custom scheme (used by the web
  /// page's "Open in Atlix" button).
  static Uri toAppSchemeUri(Uri shareUri) =>
      Uri(scheme: appScheme, host: 'pin', query: shareUri.query);

  /// Parses a share link. Accepts `https://markcwatson.dev/atlix/pin?...`
  /// (with or without a trailing slash or `www.`), `atlix://pin?...`, and
  /// the same parameters in the fragment (`#lat=...`). Returns null for
  /// anything that isn't a share link or has missing/invalid coordinates.
  static SharedWaypoint? parse(Uri uri) {
    if (!isShareLink(uri)) return null;
    var params = uri.queryParameters;
    if (!params.containsKey('lat') && uri.fragment.contains('=')) {
      try {
        params = Uri.splitQueryString(uri.fragment);
      } catch (_) {
        return null;
      }
    }
    String? pick(List<String> keys) {
      for (final k in keys) {
        final v = params[k];
        if (v != null) return v;
      }
      return null;
    }

    final lat = double.tryParse(pick(['lat', 'latitude'])?.trim() ?? '');
    final lng = double.tryParse(
      pick(['lng', 'lon', 'long', 'longitude'])?.trim() ?? '',
    );
    if (lat == null || lng == null) return null;
    if (!isValidLatitude(lat) || !isValidLongitude(lng)) return null;

    final icon = pick(['icon', 'i'])?.trim();
    return SharedWaypoint(
      latitude: lat,
      longitude: lng,
      name: _truncate(_clean(pick(['name', 'n'])), maxNameLength),
      typeId: WaypointTypes.isKnown(icon) ? icon! : WaypointTypes.defaultId,
      note: _truncate(_clean(pick(['notes', 'note', 'd'])), maxNoteLength),
    );
  }

  /// True when [uri] points at a waypoint share link (valid or not).
  static bool isShareLink(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme == appScheme) {
      final h = uri.host.toLowerCase();
      final p = _stripSlash(uri.path);
      return (h == 'pin' && p.isEmpty) || (h.isEmpty && p == '/pin');
    }
    if (scheme == 'https' || scheme == 'http') {
      final h = uri.host.toLowerCase();
      if (h != host && h != 'www.$host') return false;
      return _stripSlash(uri.path) == path;
    }
    return false;
  }

  /// Text placed in the native share sheet: name, a short note excerpt,
  /// the coordinates (usable even without the link) and the link.
  static String shareMessage({
    required String name,
    required double latitude,
    required double longitude,
    required Uri link,
    String? note,
  }) {
    final lines = <String>[_clean(name) ?? 'Waypoint'];
    final excerpt = _truncate(_clean(note), messageNoteLength);
    if (excerpt != null) lines.add(excerpt);
    lines.add('${formatCoordinate(latitude)}, ${formatCoordinate(longitude)}');
    lines.add(link.toString());
    return lines.join('\n');
  }

  /// Share message for a saved pin.
  static String shareMessageForPoi(Poi poi) => shareMessage(
    name: poi.displayName,
    latitude: poi.latitude,
    longitude: poi.longitude,
    note: poi.note,
    link: encodePoi(poi),
  );

  static bool isValidLatitude(double v) => v.isFinite && v >= -90 && v <= 90;
  static bool isValidLongitude(double v) => v.isFinite && v >= -180 && v <= 180;

  /// 6 decimals, trailing zeros removed, never "-0".
  static String formatCoordinate(double v) {
    var s = v.toStringAsFixed(6);
    if (s.contains('.')) {
      s = s.replaceFirst(RegExp(r'0+$'), '');
      if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    }
    if (s == '-0') s = '0';
    return s;
  }

  static String _stripSlash(String p) =>
      p.length > 1 && p.endsWith('/') ? p.substring(0, p.length - 1) : p;

  /// Trims, collapses control characters, and returns null when empty.
  static String? _clean(String? s) {
    if (s == null) return null;
    final cleaned = s
        .replaceAll('\r\n', '\n')
        .replaceAll(RegExp(r'[\u0000-\u0009\u000B-\u001F\u007F]'), ' ')
        .trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  /// Shortens to [max] code points (never splitting a surrogate pair).
  static String? _truncate(String? s, int max) {
    if (s == null) return null;
    final runes = s.runes;
    if (runes.length <= max) return s;
    return '${String.fromCharCodes(runes.take(max - 1)).trimRight()}$_ellipsis';
  }
}
