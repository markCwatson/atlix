import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../models/calibration_record.dart';
import '../models/calibration_session.dart';
import '../models/shotgun_setup.dart';
import 'calibration_blender.dart';

/// Persists shotgun calibration records and session history using Hive.
///
/// Every record is keyed by exactly one profile id (`cal_<profileId>`), so a
/// calibration can never bleed into another profile.
class ShotgunService {
  static const _boxName = 'shotgun_calibrations';
  static const _recordPrefix = 'cal_';
  static const _sessionPrefix = 'sessions_';

  /// Bumped whenever any calibration is saved or deleted so listeners (e.g.
  /// the map's effective-range circle) can reload.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  Future<Box<String>> _openBox() => Hive.openBox<String>(_boxName);

  // ── Calibration Records ────────────────────────────────────────────

  Future<void> saveCalibration(String setupId, CalibrationRecord record) async {
    final box = await _openBox();
    await box.put('$_recordPrefix$setupId', jsonEncode(record.toJson()));
    revision.value++;
  }

  /// Raw record for [setupId] (may be a legacy v1 record). Returns null for
  /// missing or unreadable records rather than throwing.
  Future<CalibrationRecord?> loadCalibration(String setupId) async {
    final box = await _openBox();
    final raw = box.get('$_recordPrefix$setupId');
    if (raw == null) return null;
    try {
      return CalibrationRecord.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  /// Calibration for [setup], migrating a legacy v1 record by replaying its
  /// stored photo sessions through the current maths. Returns null when a
  /// legacy record has no sessions to rebuild from (its multipliers are
  /// known-bad and are never applied).
  Future<CalibrationRecord?> loadCalibrationFor(ShotgunSetup setup) async {
    final rec = await loadCalibration(setup.id);
    if (rec == null || !rec.isLegacy) return rec;
    final sessions = await loadSessions(setup.id);
    final rebuilt = CalibrationBlender.rebuild(sessions, setup);
    if (rebuilt == null) return null;
    await saveCalibration(setup.id, rebuilt);
    return rebuilt;
  }

  Future<void> deleteCalibration(String setupId) async {
    final box = await _openBox();
    await box.delete('$_recordPrefix$setupId');
    await box.delete('$_sessionPrefix$setupId');
    revision.value++;
  }

  // ── Session History ────────────────────────────────────────────────

  Future<void> saveSession(String setupId, CalibrationSession session) async {
    final box = await _openBox();
    final key = '$_sessionPrefix$setupId';
    final raw = box.get(key);
    final List<Map<String, dynamic>> list;
    if (raw != null) {
      list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    } else {
      list = [];
    }
    list.insert(0, session.toJson()); // newest first
    await box.put(key, jsonEncode(list));
  }

  Future<List<CalibrationSession>> loadSessions(String setupId) async {
    final box = await _openBox();
    final raw = box.get('$_sessionPrefix$setupId');
    if (raw == null) return [];
    try {
      final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      return list.map(CalibrationSession.fromJson).toList();
    } catch (_) {
      return [];
    }
  }
}
