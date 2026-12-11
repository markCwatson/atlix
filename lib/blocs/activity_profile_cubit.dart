import 'package:flutter_bloc/flutter_bloc.dart';

import '../models/activity_profile.dart';
import '../services/activity_profile_service.dart';

/// Holds the current [ActivityProfile]. Starts at [ActivityProfile.all] so
/// existing users see every tool until they choose otherwise.
class ActivityProfileCubit extends Cubit<ActivityProfile> {
  final ActivityProfileService _service;

  ActivityProfileCubit(this._service) : super(ActivityProfile.all);

  Future<void> load() async {
    final saved = await _service.load();
    if (!isClosed) emit(saved);
  }

  Future<void> select(ActivityProfile profile) async {
    if (profile == state) return;
    emit(profile);
    await _service.save(profile);
  }
}
