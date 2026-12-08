import 'dart:convert';

import 'package:hive/hive.dart';

import '../models/waypoint_types.dart';

/// Remembers the waypoint types the user saved most recently (Hive).
class WaypointRecentsService {
  static const boxName = 'waypoint_prefs';
  static const _key = 'recent_types';

  /// How many types the "Recently Used" row holds (More/Less is extra).
  static const maxRecents = 4;

  Future<Box<String>> _open() => Hive.openBox<String>(boxName);

  /// Most recent first, always [maxRecents] long: gaps are filled from
  /// [WaypointTypes.defaultRecentIds]. Unknown ids are dropped.
  Future<List<String>> load() async {
    final box = await _open();
    final raw = box.get(_key);
    var stored = <String>[];
    if (raw != null) {
      try {
        stored = (jsonDecode(raw) as List).whereType<String>().toList();
      } catch (_) {}
    }
    return fill(stored);
  }

  /// Moves [typeId] to the front and persists the list.
  Future<List<String>> markUsed(String typeId) async {
    final current = await load();
    final next = fill([typeId, ...current.where((id) => id != typeId)]);
    final box = await _open();
    await box.put(_key, jsonEncode(next));
    return next;
  }

  /// De-duplicates [ids], drops unknown ids, then pads with the defaults.
  static List<String> fill(List<String> ids) {
    final out = <String>[];
    for (final id in [...ids, ...WaypointTypes.defaultRecentIds]) {
      if (WaypointTypes.isKnown(id) && !out.contains(id)) out.add(id);
      if (out.length == maxRecents) break;
    }
    return out;
  }
}
