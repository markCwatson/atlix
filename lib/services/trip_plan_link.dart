/// A trip plan shared as a static link a friend can open in any browser.
class TripPlan {
  final double latitude;
  final double longitude;
  final String? title;

  /// Expected return time (stored and shared in UTC, minute precision).
  final DateTime? expectedReturn;
  final String? notes;
  final String? emergencyNote;

  const TripPlan({
    required this.latitude,
    required this.longitude,
    this.title,
    this.expectedReturn,
    this.notes,
    this.emergencyNote,
  });

  @override
  bool operator ==(Object other) =>
      other is TripPlan &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.title == title &&
      other.expectedReturn == expectedReturn &&
      other.notes == notes &&
      other.emergencyNote == emergencyNote;

  @override
  int get hashCode => Object.hash(
    latitude,
    longitude,
    title,
    expectedReturn,
    notes,
    emergencyNote,
  );
}

/// Encodes / decodes `https://markcwatson.dev/atlix/trip?v=1&…` links.
///
/// Query contract (v=1), all values percent-encoded UTF-8:
/// - `v`      required, `1`
/// - `lat`    required, trailhead latitude, decimal degrees (-90..90, 5 dp)
/// - `lng`    required, trailhead longitude, decimal degrees (-180..180, 5 dp)
/// - `title`  optional, ≤ 80 characters
/// - `ret`    optional, expected return, UTC ISO-8601 `YYYY-MM-DDTHH:MMZ`
/// - `notes`  optional, ≤ 500 characters
/// - `emerg`  optional, emergency note, ≤ 300 characters
/// Unknown parameters are ignored; empty optional values are omitted.
class TripPlanLink {
  const TripPlanLink._();

  static const host = 'markcwatson.dev';
  static const path = '/atlix/trip';
  static const version = '1';
  static const maxTitle = 80;
  static const maxNotes = 500;
  static const maxEmergency = 300;

  static Uri encode(TripPlan plan) {
    _checkCoords(plan.latitude, plan.longitude);
    final params = <String, String>{
      'v': version,
      'lat': plan.latitude.toStringAsFixed(5),
      'lng': plan.longitude.toStringAsFixed(5),
    };
    void put(String key, String? value, int max) {
      final v = _clean(value, max);
      if (v != null) params[key] = v;
    }

    put('title', plan.title, maxTitle);
    final ret = plan.expectedReturn;
    if (ret != null) params['ret'] = formatReturn(ret);
    put('notes', plan.notes, maxNotes);
    put('emerg', plan.emergencyNote, maxEmergency);
    return Uri.https(host, path, params);
  }

  /// Parses a trip link. Throws [FormatException] if it isn't a valid v1 link.
  static TripPlan decode(Uri uri) {
    if (uri.host != host) throw const FormatException('Not an Atlix link');
    final p = uri.path.endsWith('/')
        ? uri.path.substring(0, uri.path.length - 1)
        : uri.path;
    if (p != path) throw const FormatException('Not a trip link');
    final q = uri.queryParameters;
    if (q['v'] != version) {
      throw FormatException('Unsupported trip link version: ${q['v']}');
    }
    final lat = double.tryParse(q['lat'] ?? '');
    final lng = double.tryParse(q['lng'] ?? '');
    if (lat == null || lng == null) {
      throw const FormatException('Missing trailhead coordinates');
    }
    _checkCoords(lat, lng);
    DateTime? ret;
    final rawRet = q['ret'];
    if (rawRet != null && rawRet.isNotEmpty) {
      ret = DateTime.tryParse(rawRet)?.toUtc();
      if (ret == null) throw FormatException('Bad return time: $rawRet');
    }
    return TripPlan(
      latitude: lat,
      longitude: lng,
      title: _clean(q['title'], maxTitle),
      expectedReturn: ret,
      notes: _clean(q['notes'], maxNotes),
      emergencyNote: _clean(q['emerg'], maxEmergency),
    );
  }

  static TripPlan? tryDecode(String link) {
    try {
      return decode(Uri.parse(link.trim()));
    } on FormatException {
      return null;
    }
  }

  /// UTC, minute precision: `2026-12-12T22:30Z`.
  static String formatReturn(DateTime t) {
    final u = t.toUtc();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${u.year.toString().padLeft(4, '0')}-${two(u.month)}-${two(u.day)}'
        'T${two(u.hour)}:${two(u.minute)}Z';
  }

  static void _checkCoords(double lat, double lng) {
    if (!lat.isFinite || lat < -90 || lat > 90) {
      throw FormatException('Latitude out of range: $lat');
    }
    if (!lng.isFinite || lng < -180 || lng > 180) {
      throw FormatException('Longitude out of range: $lng');
    }
  }

  /// Trims, drops empty values, and caps length by characters (runes) so
  /// emoji are never split.
  static String? _clean(String? value, int max) {
    final v = value?.trim();
    if (v == null || v.isEmpty) return null;
    final runes = v.runes;
    if (runes.length <= max) return v;
    return String.fromCharCodes(runes.take(max)).trimRight();
  }
}
