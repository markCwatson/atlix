import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hive/hive.dart';

import '../models/camp_target.dart';

class BackToCampState extends Equatable {
  final CampTarget? target;

  /// Whether the compact HUD banner is showing on the map.
  final bool hudVisible;

  const BackToCampState({this.target, this.hudVisible = false});

  bool get showHud => hudVisible && target != null;

  @override
  List<Object?> get props => [target, hudVisible];
}

/// Persists the Back-to point (not the HUD toggle).
abstract class CampTargetStore {
  Future<CampTarget?> load();
  Future<void> save(CampTarget? target);
}

/// Stores the target as JSON in the shared Hive `settings` box.
class HiveCampTargetStore implements CampTargetStore {
  static const boxName = 'settings';
  static const key = 'back_to_camp_target';

  const HiveCampTargetStore();

  @override
  Future<CampTarget?> load() async {
    try {
      final box = await Hive.openBox(boxName);
      final raw = box.get(key);
      if (raw is! String) return null;
      return CampTarget.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('[BackToCamp] load failed: $e');
      return null;
    }
  }

  @override
  Future<void> save(CampTarget? target) async {
    try {
      final box = await Hive.openBox(boxName);
      if (target == null) {
        await box.delete(key);
      } else {
        await box.put(key, jsonEncode(target.toJson()));
      }
    } catch (e) {
      debugPrint('[BackToCamp] save failed: $e');
    }
  }
}

/// State for the one-tap "Back to Truck / Camp" mode.
class BackToCampCubit extends Cubit<BackToCampState> {
  final CampTargetStore _store;

  BackToCampCubit({CampTargetStore store = const HiveCampTargetStore()})
    : _store = store,
      super(const BackToCampState());

  Future<void> load() async {
    final target = await _store.load();
    if (isClosed || target == null || state.target != null) return;
    emit(BackToCampState(target: target));
  }

  /// Set the Back-to point and (by default) show the HUD right away.
  Future<void> setTarget(CampTarget target, {bool showHud = true}) async {
    emit(BackToCampState(target: target, hudVisible: showHud));
    await _store.save(target);
  }

  void showHud() {
    if (state.target == null) return;
    emit(BackToCampState(target: state.target, hudVisible: true));
  }

  void hideHud() => emit(BackToCampState(target: state.target));

  Future<void> clear() async {
    emit(const BackToCampState());
    await _store.save(null);
  }

  /// True when [poiId] is the current Back-to point.
  bool isTargetPoi(String poiId) => state.target?.poiId == poiId;
}
