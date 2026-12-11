import 'package:flutter/material.dart';

import '../models/activity_profile.dart';
import 'toolbar_sheets.dart';

/// Settings sheet opened from the map's settings button. Today it holds the
/// Activity Profile choice; picking one applies it and closes the sheet.
class SettingsSheet extends StatelessWidget {
  final ActivityProfile current;
  final ValueChanged<ActivityProfile> onSelect;

  const SettingsSheet({
    super.key,
    required this.current,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return ToolbarSheetScaffold(
      title: 'Settings',
      children: [
        const Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              'ACTIVITY PROFILE',
              style: TextStyle(
                color: Colors.white54,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
              ),
            ),
          ),
        ),
        for (final profile in ActivityProfile.values)
          _ProfileOption(
            profile: profile,
            selected: profile == current,
            onTap: () {
              onSelect(profile);
              Navigator.of(context).maybePop();
            },
          ),
      ],
    );
  }
}

class _ProfileOption extends StatelessWidget {
  final ActivityProfile profile;
  final bool selected;
  final VoidCallback onTap;

  const _ProfileOption({
    required this.profile,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        selected: selected,
        button: true,
        child: ListTile(
          key: ValueKey('activity-${profile.name}'),
          leading: Icon(
            profile.icon,
            color: selected ? Colors.orangeAccent : Colors.white70,
            size: 28,
          ),
          title: Text(
            profile.label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            profile.description,
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          trailing: Icon(
            selected ? Icons.check_circle : Icons.circle_outlined,
            color: selected ? Colors.orangeAccent : Colors.white24,
          ),
          onTap: onTap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: selected
                ? const BorderSide(color: Colors.orangeAccent)
                : BorderSide.none,
          ),
          tileColor: Colors.grey[800],
        ),
      ),
    );
  }
}
