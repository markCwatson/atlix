import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../models/plant_result.dart';

/// Offline service providing wildlife and game forage data for plant species.
///
/// Data is bundled in `assets/models/plant_forage.json` and keyed by species
/// class name (e.g. `quercus_alba`). Sourced from USDA FEIS, USDA Plants,
/// USFS Silvics, and state wildlife agency forage guides.
class PlantForageService {
  static Map<String, PlantForageInfo>? _forageDb;
  static bool _initAttempted = false;

  /// Load the forage database from the bundled asset.
  static Future<void> init() async {
    if (_initAttempted && _forageDb != null) return;
    _initAttempted = true;

    try {
      final jsonStr = await rootBundle.loadString(
        'assets/models/plant_forage.json',
      );
      final raw = jsonDecode(jsonStr) as Map<String, dynamic>;
      _forageDb = raw.map(
        (key, value) => MapEntry(
          key.toLowerCase().replaceAll(' ', '_'),
          PlantForageInfo.fromJson(value as Map<String, dynamic>),
        ),
      );
      debugPrint(
        '[PlantForageService] Loaded forage data for ${_forageDb!.length} species',
      );
    } catch (e) {
      debugPrint('[PlantForageService] Failed to load forage data: $e');
      _forageDb = null;
    }
  }

  /// Look up wildlife forage info for a species by its class or scientific name.
  ///
  /// Returns null if the species has no documented wildlife forage value
  /// (e.g. toxic, avoided, or unpalatable plants).
  static PlantForageInfo? lookup(String className) {
    if (_forageDb == null) return null;
    final key = className.toLowerCase().replaceAll(' ', '_');
    return _forageDb![key];
  }

  /// Total count of species with documented forage data.
  static int get documentedSpeciesCount => _forageDb?.length ?? 0;

  /// Whether the forage database has been initialized and loaded.
  static bool get isInitialized => _forageDb != null;

  /// Directly set database (for testing).
  @visibleForTesting
  static void setForageDbForTesting(Map<String, PlantForageInfo> db) {
    _forageDb = db;
    _initAttempted = true;
  }

  /// Reset service (for testing).
  @visibleForTesting
  static void resetForTesting() {
    _forageDb = null;
    _initAttempted = false;
  }
}
