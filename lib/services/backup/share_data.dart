import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../../models/camping_trip.dart';
import '../../models/campsite.dart';
import '../../models/gpx_route.dart';
import '../../models/hike_track.dart';
import '../../models/hunting_spot.dart';
import '../../models/plant_result.dart';
import '../../models/poi.dart';
import '../../models/waypoint_folder.dart';
import '../../models/track_result.dart';
import '../../models/trip.dart';
import '../saved_photo_store.dart';

/// Which backup domains can travel in a share file.
class ShareDomains {
  ShareDomains._();

  /// Shareable domains in the order an import handles them: an item is
  /// placed before anything that refers to it.
  static const order = <String>[
    'hikes',
    'my_camps',
    'waypoint_folders',
    'waypoints',
    'gpx_routes',
    'track_ids',
    'plant_ids',
    'trips',
    'camping_trips',
    'hunting_spots',
  ];

  static bool isShareable(String id) => order.contains(id);

  static const _keyedPrefixes = <String, String>{
    'gpx_routes': 'route:',
    'my_camps': '',
    'camping_trips': '',
    'hunting_spots': '',
  };

  static bool isKeyed(String domain) => _keyedPrefixes.containsKey(domain);

  static const _nouns = <String, (String, String)>{
    'waypoint_folders': ('folder', 'folders'),
    'waypoints': ('waypoint', 'waypoints'),
    'hikes': ('hike', 'hikes'),
    'gpx_routes': ('route', 'routes'),
    'my_camps': ('camp', 'camps'),
    'camping_trips': ('camping trip', 'camping trips'),
    'hunting_spots': ('hunting spot', 'hunting spots'),
    'trips': ('trip', 'trips'),
    'track_ids': ('track ID', 'track IDs'),
    'plant_ids': ('plant ID', 'plant IDs'),
  };

  /// Display order for summaries.
  static const summaryOrder = <String>[
    'hunting_spots',
    'camping_trips',
    'trips',
    'my_camps',
    'hikes',
    'waypoint_folders',
    'gpx_routes',
    'waypoints',
    'track_ids',
    'plant_ids',
  ];

  static String count(String domain, int n) {
    final (one, many) = _nouns[domain] ?? ('item', 'items');
    return '$n ${n == 1 ? one : many}';
  }

  /// "12 waypoints, 2 hikes, 1 camping trip".
  static String summary(Map<String, int> counts) {
    final parts = [
      for (final d in summaryOrder)
        if ((counts[d] ?? 0) > 0) count(d, counts[d]!),
    ];
    return parts.isEmpty ? 'Nothing' : parts.join(', ');
  }

  /// The record itself, unwrapped from a keyed entry.
  static Map<String, dynamic> recordOf(String domain, Object? entry) {
    final m = (entry as Map).cast<String, dynamic>();
    return isKeyed(domain) ? (m['value'] as Map).cast<String, dynamic>() : m;
  }

  static String idOf(String domain, Object? entry) {
    if (isKeyed(domain)) {
      final key = (entry as Map)['key'] as String;
      return key.substring(_keyedPrefixes[domain]!.length);
    }
    return '${(entry as Map)['id']}';
  }

  static Object wrap(String domain, String id, Map<String, dynamic> record) =>
      isKeyed(domain)
      ? {'key': '${_keyedPrefixes[domain]}$id', 'value': record}
      : record;

  static List<String> photoFields(String domain) => switch (domain) {
    'waypoints' => const ['photoPaths', 'photoPath'],
    'track_ids' || 'plant_ids' => const ['imagePath'],
    'my_camps' => const ['photoPath'],
    'camping_trips' => const ['photoPaths'],
    _ => const [],
  };

  static bool usesWaypointPhotos(String domain) =>
      domain != 'track_ids' && domain != 'plant_ids';

  /// The record as the app's model writes it, so records saved by different
  /// builds compare equal.
  static Map<String, dynamic> canonical(String domain, Map<String, dynamic> r) {
    final copy = deepCopy(r);
    final Map<String, dynamic> out = switch (domain) {
      'waypoint_folders' => WaypointFolder.fromJson(copy).toJson(),
      'waypoints' => Poi.fromJson(copy).toJson(),
      'hikes' => HikeTrack.fromJson(copy).toJson(),
      'gpx_routes' => GpxRoute.fromJson(copy).toJson(),
      'my_camps' => Campsite.fromJson(copy).toJson(),
      'camping_trips' => CampingTrip.fromJson(copy).toJson(),
      'hunting_spots' => HuntingSpot.fromJson(copy).toJson(),
      'trips' => Trip.fromJson(copy).toJson(),
      'track_ids' => TrackResult.fromJson(copy).toJson(),
      'plant_ids' => PlantResult.fromJson(copy).toJson(),
      _ => copy,
    };
    return deepCopy(out);
  }
}

Map<String, dynamic> deepCopy(Map<String, dynamic> m) =>
    (jsonDecode(jsonEncode(m)) as Map).cast<String, dynamic>();

String sha256Hex(List<int> bytes) => Sha256()
    .toSync()
    .hashSync(bytes)
    .bytes
    .map((b) => b.toRadixString(16).padLeft(2, '0'))
    .join();

/// JSON with sorted keys, for comparing records.
String stableJson(Object? v) => jsonEncode(_sorted(v));

Object? _sorted(Object? v) {
  if (v is Map) {
    final keys = v.keys.map((k) => '$k').toList()..sort();
    return {for (final k in keys) k: _sorted(v[k])};
  }
  if (v is List) return [for (final e in v) _sorted(e)];
  return v;
}

List<String> _ids(Object? v) =>
    v is List ? v.whereType<String>().toList() : const [];

/// The items a user picked to share: domain id to record ids.
class ShareSelection {
  final Map<String, Set<String>> items;
  const ShareSelection(this.items);

  factory ShareSelection.of(String domain, Iterable<String> ids) =>
      ShareSelection({domain: ids.toSet()});

  bool get isEmpty => items.values.every((s) => s.isEmpty);
}

/// Picks the selected records out of [all] and adds everything they need on
/// another phone: a trip's camps, routes, hikes and waypoints, and the
/// waypoints and identifications recorded on a hike.
Map<String, List<dynamic>> collectShareRecords(
  Map<String, List<dynamic>> all,
  ShareSelection selection,
) {
  final spots = selection.items['hunting_spots'];
  if (spots == null || spots.isEmpty) {
    return _collectShareRecords(all, selection);
  }
  final other = ShareSelection({
    for (final e in selection.items.entries)
      if (e.key != 'hunting_spots') e.key: e.value,
  });
  final fromSpots = _collectShareRecords(
    all,
    ShareSelection({'hunting_spots': spots}),
    onlySpotAssets: true,
  );
  if (other.isEmpty) return fromSpots;

  final fromOther = _collectShareRecords(all, other);
  final out = <String, List<dynamic>>{};
  for (final d in ShareDomains.order) {
    final seen = <String>{};
    final records = <dynamic>[];
    for (final e in [...?fromOther[d], ...?fromSpots[d]]) {
      if (seen.add(ShareDomains.idOf(d, e))) records.add(e);
    }
    if (records.isNotEmpty) out[d] = records;
  }
  return out;
}

Map<String, List<dynamic>> _collectShareRecords(
  Map<String, List<dynamic>> all,
  ShareSelection selection, {
  bool onlySpotAssets = false,
}) {
  final index = <String, Map<String, Object?>>{
    for (final d in ShareDomains.order)
      d: {for (final e in all[d] ?? const []) ShareDomains.idOf(d, e): e},
  };
  final picked = <String, Set<String>>{};
  final queue = <(String, String)>[];
  void add(String d, String id) {
    if (!(index[d]?.containsKey(id) ?? false)) return;
    if (picked.putIfAbsent(d, () => {}).add(id)) queue.add((d, id));
  }

  for (final e in selection.items.entries) {
    for (final id in e.value) {
      add(e.key, id);
    }
  }
  while (queue.isNotEmpty) {
    final (d, id) = queue.removeLast();
    final r = ShareDomains.recordOf(d, index[d]![id]);
    switch (d) {
      case 'camping_trips' || 'trips':
        for (final x in _ids(r['routeIds'])) {
          add('gpx_routes', x);
        }
        for (final x in _ids(r['hikeIds'])) {
          add('hikes', x);
        }
        for (final x in _ids(r['waypointIds'])) {
          add('waypoints', x);
        }
        for (final day in (r['days'] as List?) ?? const []) {
          if (day is! Map) continue;
          for (final x in _ids(day['routeIds'])) {
            add('gpx_routes', x);
          }
          for (final x in _ids(day['hikeIds'])) {
            add('hikes', x);
          }
        }
        for (final n in (r['nights'] as List?) ?? const []) {
          if (n is Map && n['campsiteId'] is String) {
            add('my_camps', n['campsiteId'] as String);
          }
        }
      case 'waypoint_folders':
        // A folder included only as a waypoint's label must not disclose the
        // other waypoints stored in that folder.
        if (selection.items['waypoint_folders']?.contains(id) ?? false) {
          for (final wp in index['waypoints']!.entries) {
            if (ShareDomains.recordOf('waypoints', wp.value)['folderId'] ==
                id) {
              add('waypoints', wp.key);
            }
          }
        }
      case 'waypoints':
        final folderId = r['folderId'];
        if (folderId is String && folderId.isNotEmpty) {
          add('waypoint_folders', folderId);
        }
        // A hunting spot includes only the route saved on that spot.
        if (onlySpotAssets) break;
        // Pull in any saved walk-in routes linked to this stand/waypoint.
        for (final rt in index['gpx_routes']!.entries) {
          if (ShareDomains.recordOf('gpx_routes', rt.value)['targetPoiId'] ==
              id) {
            add('gpx_routes', rt.key);
          }
        }
      case 'gpx_routes':
        if (onlySpotAssets) break;
        final targetPoiId = r['targetPoiId'];
        if (targetPoiId is String && targetPoiId.isNotEmpty) {
          add('waypoints', targetPoiId);
        }
      case 'hikes':
        for (final child in const ['waypoints', 'track_ids', 'plant_ids']) {
          for (final c in index[child]!.entries) {
            if (ShareDomains.recordOf(child, c.value)['hikeId'] == id) {
              add(child, c.key);
            }
          }
        }
      case 'hunting_spots':
        final standId = r['standPoiId'];
        if (standId is String && standId.isNotEmpty) {
          add('waypoints', standId);
        }
        final parkingId = r['parkingPoiId'];
        if (parkingId is String && parkingId.isNotEmpty) {
          add('waypoints', parkingId);
        }
        final routeId = r['walkInRouteId'];
        if (routeId is String && routeId.isNotEmpty) {
          add('gpx_routes', routeId);
        }
        for (final x in _ids(r['linkedPoiIds'])) {
          add('waypoints', x);
        }
    }
  }

  final out = <String, List<dynamic>>{};
  for (final d in ShareDomains.order) {
    final ids = picked[d];
    if (ids == null || ids.isEmpty) continue;
    out[d] = [
      for (final e in index[d]!.entries)
        if (ids.contains(e.key))
          ShareDomains.wrap(
            d,
            e.key,
            _forSharing(d, deepCopy(ShareDomains.recordOf(d, e.value))),
          ),
    ];
  }
  return out;
}

/// Drops what only makes sense on the sender's phone.
Map<String, dynamic> forSharing(String domain, Map<String, dynamic> r) =>
    _forSharing(domain, r);

Map<String, dynamic> _forSharing(String domain, Map<String, dynamic> r) {
  if (domain == 'camping_trips') {
    r.remove('offlineRegionId');
    // A friend's trip arrives as a plan rather than taking over as active.
    if (r['status'] == CampingTripStatus.active.name) {
      r.remove('status');
      r.remove('startedAt');
      r.remove('endedAt');
    }
  }
  if (domain == 'trips' && r.containsKey('offlineRegionNames')) {
    r['offlineRegionNames'] = <String>[];
  }
  if (domain == 'hunting_spots') {
    r.remove('visibility');
    r.remove('walkInRouteDetached');
    final solutions = r['ballisticSolutions'];
    if (solutions is List) {
      for (final s in solutions) {
        if (s is Map) s.remove('profileId');
      }
    }
  }
  return r;
}

/// Rewrites every photo reference in [r] through [rename].
Map<String, dynamic> mapPhotos(
  String domain,
  Map<String, dynamic> r,
  String Function(String name) rename,
) {
  for (final f in ShareDomains.photoFields(domain)) {
    final v = r[f];
    if (v is List) {
      r[f] = [
        for (final p in v.whereType<String>())
          if (p.isNotEmpty) rename(SavedPhotoStore.fileName(p)),
      ];
    } else if (v is String && v.isNotEmpty) {
      r[f] = rename(SavedPhotoStore.fileName(v));
    }
  }
  return r;
}

List<String> photosOf(String domain, Map<String, dynamic> r) {
  final out = <String>{};
  mapPhotos(domain, deepCopy(r), (n) {
    out.add(n);
    return n;
  });
  return out.toList();
}

/// Rewrites the links inside [r]. [map] returns the id to use, or null to
/// drop the link.
Map<String, dynamic> remapLinks(
  String domain,
  Map<String, dynamic> r,
  String? Function(String target, String id) map,
) {
  void list(Map m, String field, String target) {
    final v = m[field];
    if (v is! List) return;
    m[field] = [for (final id in v.whereType<String>()) ?map(target, id)];
  }

  switch (domain) {
    case 'waypoints' || 'track_ids' || 'plant_ids':
      if (domain == 'waypoints') {
        final f = r['folderId'];
        if (f is String) {
          final n = map('waypoint_folders', f);
          if (n == null) {
            r.remove('folderId');
          } else {
            r['folderId'] = n;
          }
        }
      }
      final h = r['hikeId'];
      if (h is String) {
        final n = map('hikes', h);
        if (n == null) {
          r.remove('hikeId');
        } else {
          r['hikeId'] = n;
        }
      }
    case 'trips' || 'camping_trips':
      list(r, 'routeIds', 'gpx_routes');
      list(r, 'hikeIds', 'hikes');
      list(r, 'waypointIds', 'waypoints');
      for (final day in (r['days'] as List?) ?? const []) {
        if (day is! Map) continue;
        list(day, 'routeIds', 'gpx_routes');
        list(day, 'hikeIds', 'hikes');
      }
      for (final n in (r['nights'] as List?) ?? const []) {
        if (n is! Map || n['campsiteId'] is! String) continue;
        final c = map('my_camps', n['campsiteId'] as String);
        if (c == null) {
          n.remove('campsiteId');
        } else {
          n['campsiteId'] = c;
        }
      }
    case 'gpx_routes':
      final target = r['targetPoiId'];
      if (target is String) {
        final n = map('waypoints', target);
        if (n == null) {
          r.remove('targetPoiId');
        } else {
          r['targetPoiId'] = n;
        }
      }
    case 'hunting_spots':
      final standId = r['standPoiId'];
      if (standId is String) {
        final n = map('waypoints', standId);
        if (n != null) r['standPoiId'] = n;
      }
      final parkingId = r['parkingPoiId'];
      if (parkingId is String) {
        final n = map('waypoints', parkingId);
        if (n == null) {
          r.remove('parkingPoiId');
        } else {
          r['parkingPoiId'] = n;
        }
      }
      final routeId = r['walkInRouteId'];
      if (routeId is String) {
        final n = map('gpx_routes', routeId);
        if (n == null) {
          r.remove('walkInRouteId');
        } else {
          r['walkInRouteId'] = n;
        }
      }
      list(r, 'linkedPoiIds', 'waypoints');
  }
  return r;
}

/// A new id for a copy of [id]. Derived from the content, so importing the
/// same file again finds the copy it made before.
String copyIdFor(String domain, String id, String fingerprint, int attempt) {
  final h = sha256Hex(
    utf8.encode('$domain\u0000$id\u0000$fingerprint\u0000$attempt'),
  );
  final uuid =
      '${h.substring(0, 8)}-${h.substring(8, 12)}-4${h.substring(13, 16)}-'
      'a${h.substring(17, 20)}-${h.substring(20, 32)}';
  return domain == 'my_camps' && id.startsWith('my_') ? 'my_$uuid' : uuid;
}

/// A new file name for an imported photo whose name is taken.
String copyPhotoName(String name, String seed) {
  final dot = name.lastIndexOf('.');
  final ext = dot > 0 ? name.substring(dot) : '';
  return 'share-${sha256Hex(utf8.encode(seed)).substring(0, 24)}$ext';
}
