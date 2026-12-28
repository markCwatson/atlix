import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../models/hike_calorie_profile.dart';
import '../services/hike_calorie_prefs_service.dart';

/// Holds and persists the user's [HikeCalorieProfile] (body weight, default
/// pack weight, and default terrain).
class HikeCaloriePrefsCubit extends Cubit<HikeCalorieProfile> {
  final HikeCaloriePrefsService _service;

  HikeCaloriePrefsCubit(this._service, {HikeCalorieProfile? initial})
    : super(initial ?? HikeCalorieProfile.defaults);

  Future<void> load() async {
    final saved = await _service.load();
    if (isClosed) return;
    emit(saved);
  }

  Future<void> setBodyWeightKg(double? kg) async {
    final next = kg == null
        ? state.copyWith(clearBodyWeight: true)
        : state.copyWith(
            bodyWeightKg: kg.clamp(
              HikeCalorieProfile.minBodyWeightKg,
              HikeCalorieProfile.maxBodyWeightKg,
            ),
          );
    if (next == state) return;
    emit(next);
    await _service.save(next);
  }

  Future<void> setPackWeightKg(double kg) async {
    final clamped = kg.clamp(0.0, HikeCalorieProfile.maxPackWeightKg);
    final next = state.copyWith(packWeightKg: clamped);
    if (next == state) return;
    emit(next);
    await _service.save(next);
  }

  Future<void> setTerrain(HikeTerrain terrain) async {
    if (terrain == state.terrain) return;
    final next = state.copyWith(terrain: terrain);
    emit(next);
    await _service.save(next);
  }

  Future<void> update(HikeCalorieProfile profile) async {
    if (profile == state) return;
    emit(profile);
    await _service.save(profile);
  }
}

/// Safe context helpers that fall back cleanly when [HikeCaloriePrefsCubit]
/// is not provided (e.g. isolated widget tests).
extension HikeCaloriePrefsContext on BuildContext {
  HikeCalorieProfile get hikeCalorieProfile {
    try {
      return watch<HikeCaloriePrefsCubit>().state;
    } on ProviderNotFoundException {
      return HikeCalorieProfile.defaults;
    }
  }

  HikeCaloriePrefsCubit? get maybeHikeCaloriePrefsCubit {
    try {
      return read<HikeCaloriePrefsCubit>();
    } on ProviderNotFoundException {
      return null;
    }
  }
}
