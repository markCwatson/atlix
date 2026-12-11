import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:equatable/equatable.dart';

import '../models/weapon_profile.dart';
import '../models/shotgun_setup.dart';
import '../services/profile_service.dart';
import '../services/shotgun_service.dart';

// --- States ---

abstract class ProfileState extends Equatable {
  const ProfileState();
  @override
  List<Object?> get props => [];
}

class ProfileInitial extends ProfileState {
  const ProfileInitial();
}

class ProfileLoaded extends ProfileState {
  final WeaponProfile profile; // currently active
  final List<WeaponProfile> profiles; // all saved profiles
  final int activeIndex;
  const ProfileLoaded(
    this.profile, {
    this.profiles = const [],
    this.activeIndex = 0,
  });
  @override
  List<Object?> get props => [profile, profiles, activeIndex];
}

class ProfileEmpty extends ProfileState {
  const ProfileEmpty();
}

// --- Cubit ---

class ProfileCubit extends Cubit<ProfileState> {
  final ProfileService _service;
  final ShotgunService _shotgunService;

  ProfileCubit(this._service, {ShotgunService? shotgunService})
    : _shotgunService = shotgunService ?? ShotgunService(),
      super(const ProfileInitial());

  /// Calibration belongs to exactly one shotgun profile — remove it with it.
  Future<void> _cascadeDelete(WeaponProfile? removed) async {
    if (removed is ShotgunSetup) {
      await _shotgunService.deleteCalibration(removed.id);
    }
  }

  Future<void> load() async {
    final profiles = await _service.loadProfiles();
    if (profiles.isEmpty) {
      emit(const ProfileEmpty());
      return;
    }
    final idx = await _service.loadActiveIndex();
    final safeIdx = idx < profiles.length ? idx : 0;
    emit(
      ProfileLoaded(
        profiles[safeIdx],
        profiles: profiles,
        activeIndex: safeIdx,
      ),
    );
  }

  /// Save an edited profile back to its own slot (matched by id, then by
  /// [index]); never overwrites a different (e.g. the active) profile.
  Future<void> save(WeaponProfile profile, {int? index}) async {
    await _service.saveProfile(profile, index: index);
    await load(); // reload full list
  }

  /// Add a new profile and make it active.
  Future<void> add(WeaponProfile profile) async {
    final profiles = await _service.loadProfiles();
    profiles.add(profile);
    await _service.saveProfiles(profiles);
    await _service.saveActiveIndex(profiles.length - 1);
    await load();
  }

  /// Switch active profile by index.
  Future<void> setActive(int index) async {
    await _service.saveActiveIndex(index);
    await load();
  }

  /// Delete a profile by index.
  Future<void> deleteAt(int index) async {
    final profiles = await _service.loadProfiles();
    if (index < 0 || index >= profiles.length) return;
    final active = await _service.loadActiveIndex();
    final removed = profiles.removeAt(index);
    await _service.saveProfiles(profiles);
    await _cascadeDelete(removed);
    if (profiles.isEmpty) {
      emit(const ProfileEmpty());
    } else {
      // Keep the same profile active when another one is deleted.
      final next = index < active ? active - 1 : (index == active ? 0 : active);
      await _service.saveActiveIndex(next.clamp(0, profiles.length - 1));
      await load();
    }
  }

  Future<void> delete() async {
    final removed = await _service.deleteProfile();
    await _cascadeDelete(removed);
    await load();
    final profiles = await _service.loadProfiles();
    if (profiles.isEmpty) {
      emit(const ProfileEmpty());
    }
  }
}
