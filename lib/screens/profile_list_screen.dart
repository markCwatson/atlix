import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../blocs/profile_cubit.dart';
import '../blocs/shotgun_pattern_cubit.dart';
import '../blocs/subscription_cubit.dart';
import '../models/rifle_profile.dart';
import '../models/shotgun_setup.dart';
import '../models/weapon_profile.dart';
import '../widgets/upgrade_sheet.dart';
import 'profile_screen.dart';

/// Shows saved profiles with the ability to switch, add, and delete.
///
/// Free users see only their single profile and an upgrade prompt.
/// Pro users get unlimited profiles.
class ProfileListScreen extends StatelessWidget {
  const ProfileListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // Subscribes to changes:
    // When SubscriptionCubit emits a new state, this widget rebuilds
    // Rule of thumb: watch in build(), read in event handlers.
    final isPro = context.watch<SubscriptionCubit>().isPro;

    return Scaffold(
      backgroundColor: Colors.grey[900],
      appBar: AppBar(
        title: const Text('Profiles'),
        backgroundColor: Colors.grey[850],
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: () => _addProfile(context, isPro),
          ),
        ],
      ),
      // Reactive UI with BlocBuilder:
      // the cubit emits new state with updated list, and BlocBuilder rebuilds.
      body: BlocBuilder<ProfileCubit, ProfileState>(
        builder: (context, state) {
          if (state is! ProfileLoaded) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'No profiles yet',
                    style: TextStyle(color: Colors.white70, fontSize: 16),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.add),
                    label: const Text('Create Profile'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.orangeAccent,
                      foregroundColor: Colors.black,
                    ),
                    onPressed: () => _openEditor(context),
                  ),
                ],
              ),
            );
          }

          final profiles = state.profiles;
          final activeIdx = state.activeIndex;

          return Column(
            children: [
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: profiles.length,
                  itemBuilder: (context, index) {
                    final p = profiles[index];
                    final isActive = index == activeIdx;
                    return ListTile(
                      leading: Icon(
                        isActive
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        color: isActive ? Colors.orangeAccent : Colors.white38,
                      ),
                      title: Row(
                        children: [
                          Icon(
                            p is RifleProfile
                                ? Icons.gps_fixed
                                : Icons.blur_circular,
                            color: Colors.white54,
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              p.name,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: isActive
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                            ),
                          ),
                        ],
                      ),
                      subtitle: Text(
                        _profileSubtitle(p),
                        style: const TextStyle(color: Colors.white54),
                      ),
                      trailing: PopupMenuButton<String>(
                        icon: const Icon(
                          Icons.more_vert,
                          color: Colors.white54,
                        ),
                        onSelected: (value) {
                          if (value == 'edit') {
                            _openEditor(context, profile: p, index: index);
                          } else if (value == 'delete') {
                            context.read<ProfileCubit>().deleteAt(index);
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'edit',
                            child: Text('Edit'),
                          ),
                          const PopupMenuItem(
                            value: 'delete',
                            child: Text('Delete'),
                          ),
                        ],
                      ),
                      onTap: () {
                        context.read<ProfileCubit>().setActive(index);
                      },
                    );
                  },
                ),
              ),
              if (!isPro)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  color: Colors.grey[850],
                  child: _UpgradeBanner(
                    onTap: () => _showUpgradeSheet(context),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  void _addProfile(BuildContext context, bool isPro) {
    if (!isPro) {
      final state = context.read<ProfileCubit>().state;
      if (state is ProfileLoaded && state.profiles.isNotEmpty) {
        _showUpgradeSheet(context);
        return;
      }
    }
    _openEditor(context);
  }

  void _openEditor(BuildContext context, {WeaponProfile? profile, int? index}) {
    // Flutter's navigation works like a stack. push() adds a new
    //... screen on top (with a back animation). pop() removes it.
    Navigator.of(context).push(
      // MaterialPageRoute wraps the destination screen with a platform-appropriate
      //... transition animation (slide-from-right on iOS, fade-up on Android).
      MaterialPageRoute(
        builder: (_) => MultiBlocProvider(
          providers: [
            // When you push a new route, it gets a new widget tree branch.
            // The cubits from MultiBlocProvider in main.dart aren't automatically
            // ... available in the new route. You must re-provide them using
            // BlocProvider.value() (which reuses the existing instance rather
            // ... than creating a new one).
            BlocProvider.value(value: context.read<ProfileCubit>()),
            BlocProvider.value(value: context.read<SubscriptionCubit>()),
            BlocProvider.value(value: context.read<ShotgunPatternCubit>()),
          ],
          child: ProfileScreen(editProfile: profile, editIndex: index),
        ),
      ),
    );
  }

  void _showUpgradeSheet(BuildContext context) {
    showUpgradeBottomSheet(context);
  }

  String _profileSubtitle(WeaponProfile p) {
    if (p is RifleProfile) {
      return '${p.caliber}  •  ${p.muzzleVelocityFps.round()} fps  •  BC ${p.ballisticCoefficient}';
    } else if (p is ShotgunSetup) {
      return '${p.gauge.label}  •  ${p.chokeType.label}  •  ${p.shotSize.label} ${p.shotCategory.label}';
    }
    return p.name;
  }
}

class _UpgradeBanner extends StatelessWidget {
  final VoidCallback onTap;
  const _UpgradeBanner({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Row(
        children: [
          const Icon(Icons.star, color: Colors.orangeAccent, size: 20),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Upgrade to Pro for unlimited profiles, no ads, and other premium features!',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ),
          const Icon(Icons.chevron_right, color: Colors.white38),
        ],
      ),
    );
  }
}
