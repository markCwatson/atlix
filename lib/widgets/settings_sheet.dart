import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../blocs/hike_calorie_prefs_cubit.dart';
import '../blocs/units_cubit.dart';
import '../models/hike_calorie_profile.dart';
import '../models/activity_profile.dart';
import '../models/campsite.dart';
import '../models/unit_system.dart';
import '../services/units.dart';
import '../screens/backup_screen.dart';
import '../services/coordinate_format.dart';
import '../services/coordinate_format_prefs.dart';
import '../services/gps_hud_prefs.dart';
import '../services/low_power_prefs.dart';
import 'hike_calorie_info_sheet.dart';
import 'on_device_data_notice.dart';
import 'toolbar_sheets.dart';

/// Settings sheet opened from the map's settings button. It holds the
/// Activity Profile choice (picking one applies it and closes the sheet) and
/// the Units section (changes apply immediately and the sheet stays open).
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
      // Settings is a bottom sheet, so the affordance is a close (X) button.
      // Drag down, tapping outside, and the Android back button also close it.
      onClose: () => Navigator.of(context).maybePop(),
      children: [
        const _SectionHeader('ACTIVITY PROFILE'),
        for (final profile in ActivityProfile.values)
          _ProfileOption(
            profile: profile,
            selected: profile == current,
            onTap: () {
              onSelect(profile);
              Navigator.of(context).maybePop();
            },
          ),
        const SizedBox(height: 8),
        const UnitsSettingsSection(),
        const SizedBox(height: 8),
        const HikeCalorieSettingsSection(),
        const SizedBox(height: 8),
        const GpsHudSettingsSection(),
        const SizedBox(height: 8),
        const CoordinateFormatSettingsSection(),
        const SizedBox(height: 8),
        const LowPowerSettingsSection(),
        const SizedBox(height: 8),
        const BackupSettingsSection(),
        const SizedBox(height: 8),
        const DataSourcesSettingsSection(),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String text;
  const _SectionHeader(this.text);

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white54,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.8,
        ),
      ),
    ),
  );
}

/// Units settings: Imperial / Metric for distance, elevation, wind,
/// precipitation and pressure, and an independent °F / °C choice. Reads and
/// writes the app-wide [UnitsCubit].
class UnitsSettingsSection extends StatelessWidget {
  const UnitsSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<UnitsCubit, Units>(
      builder: (context, units) {
        final cubit = context.read<UnitsCubit>();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _SectionHeader('UNITS'),
            _UnitsRow(
              title: 'Distance & Elevation',
              subtitle: units.isMetric
                  ? 'km · m · km/h · mm · hPa'
                  : 'mi · ft · mph · in · inHg',
              control: _UnitToggle<MeasurementSystem>(
                keyPrefix: 'units-system',
                values: MeasurementSystem.values,
                selected: units.system,
                nameOf: (s) => s.name,
                labelOf: (s) => s.label,
                onChanged: cubit.setSystem,
              ),
            ),
            const SizedBox(height: 8),
            _UnitsRow(
              title: 'Temperature',
              control: _UnitToggle<TemperatureUnit>(
                keyPrefix: 'units-temperature',
                values: TemperatureUnit.values,
                selected: units.temperature,
                nameOf: (u) => u.name,
                labelOf: (u) => u.label,
                onChanged: cubit.setTemperature,
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 10, 4, 0),
              child: Text(
                'Ballistics always stays in yd / MOA.',
                key: ValueKey('units-ballistics-note'),
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _UnitsRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget control;

  const _UnitsRow({required this.title, this.subtitle, required this.control});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: Colors.grey[800],
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                subtitle!,
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ),
          const SizedBox(height: 10),
          SizedBox(width: double.infinity, child: control),
        ],
      ),
    );
  }
}

class _UnitToggle<T extends Enum> extends StatelessWidget {
  final String keyPrefix;
  final List<T> values;
  final T selected;
  final String Function(T) nameOf;
  final String Function(T) labelOf;
  final ValueChanged<T> onChanged;

  const _UnitToggle({
    required this.keyPrefix,
    required this.values,
    required this.selected,
    required this.nameOf,
    required this.labelOf,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<T>(
      showSelectedIcon: false,
      segments: [
        for (final v in values)
          ButtonSegment<T>(
            value: v,
            label: Text(labelOf(v), key: ValueKey('$keyPrefix-${nameOf(v)}')),
          ),
      ],
      selected: {selected},
      onSelectionChanged: (set) => onChanged(set.first),
      style: SegmentedButton.styleFrom(
        foregroundColor: Colors.white70,
        selectedForegroundColor: Colors.black,
        selectedBackgroundColor: Colors.orangeAccent,
        side: const BorderSide(color: Colors.white24),
      ),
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

/// Backup & restore: export everything to an encrypted .atlix file, or
/// import one from another phone.
class BackupSettingsSection extends StatelessWidget {
  const BackupSettingsSection({super.key});

  void _open(BuildContext context, Widget screen) {
    final nav = Navigator.of(context, rootNavigator: true);
    Navigator.of(context).maybePop();
    nav.push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const _SectionHeader('BACKUP & RESTORE'),
      ListTile(
        key: const Key('settings-on-device-notice'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
        leading: const Icon(Icons.phonelink_lock, color: Colors.white70),
        title: const Text('Your data stays on this device'),
        subtitle: const Text('Why and how to back up your data'),
        trailing: const Icon(Icons.chevron_right, color: Colors.white54),
        onTap: () => showOnDeviceDataNotice(context),
      ),
      ListTile(
        key: const Key('settings-export-backup'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
        leading: const Icon(Icons.upload_file, color: Colors.white70),
        title: const Text('Export backup'),
        subtitle: const Text('Move your data to a new phone'),
        onTap: () => _open(context, const BackupExportScreen()),
      ),
      ListTile(
        key: const Key('settings-import-backup'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
        leading: const Icon(Icons.download, color: Colors.white70),
        title: const Text('Import backup'),
        subtitle: const Text('Restore from an .atlix file'),
        onTap: () => _open(context, const BackupImportScreen()),
      ),
    ],
  );
}

/// Data sources, open-data attributions, and camping disclaimer.
class DataSourcesSettingsSection extends StatelessWidget {
  const DataSourcesSettingsSection({super.key});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const _SectionHeader('DATA SOURCES & ATTRIBUTION'),
      ListTile(
        key: const Key('settings-data-attribution'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
        leading: const Icon(Icons.info_outline, color: Colors.white70),
        title: const Text('Camping, Map & Sky Data Credits'),
        subtitle: const Text(
          'Parks Canada, Recreation.gov, BLM, USFS, BSC5, WMM2025',
        ),
        onTap: () => showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Data Sources & Attribution'),
            content: const SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '• Contains information licensed under the Open Government Licence – Canada (Parks Canada)',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  SizedBox(height: 8),
                  Text(
                    '• Data Source: Recreation.gov',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  SizedBox(height: 8),
                  Text(
                    '• U.S. Bureau of Land Management (BLM) Recreation Points (Public Domain / CC0)',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  SizedBox(height: 8),
                  Text(
                    '• U.S. Forest Service (USFS) Recreation Sites (Public Domain / CC0)',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  SizedBox(height: 8),
                  Text(
                    '• Yale Bright Star Catalogue, 5th Revised Ed. (Hoffleit & Warren, 1991 — Public Domain)',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  SizedBox(height: 8),
                  Text(
                    '• Constellation figures & names from d3-celestial (© 2015 Olaf Frohn — BSD-3-Clause)',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  SizedBox(height: 8),
                  Text(
                    '• NOAA/NCEI World Magnetic Model WMM2025 (Public Domain)',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  SizedBox(height: 8),
                  Text(
                    '• CelesTrak GP Orbital Elements for ISS (NORAD 25544)',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  SizedBox(height: 8),
                  Text(
                    '• Historical Satellite Imagery: Esri World Imagery Wayback (Esri, Maxar, Earthstar Geographics)',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  SizedBox(height: 8),
                  Text(
                    '• Canadian Property & Crown Land Services: Service Nova Scotia (NSPRD), Province of Nova Scotia (DNR / NovaRoc), Government of PEI, Gouvernement du Québec (MRNF, CC BY 4.0), Government of Saskatchewan, Government of Alberta (OGL-Alberta), Government of Yukon (GeoYukon), Manitoba Government (ROLL_ENTRY), Government of Newfoundland and Labrador (Crown Titles), Government of Northwest Territories (Federally Managed Lands), and NRCan CLSS (OGL-Canada)',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  SizedBox(height: 8),
                  Text(
                    '• International Meteor Organization (IMO) Annual Meteor Shower Calendar',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  SizedBox(height: 12),
                  Text(
                    kCampingDisclaimer,
                    style: TextStyle(
                      color: Colors.white60,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

/// Map display settings: show or hide the GPS readout panel under the
/// top-left compass. Applies immediately and is remembered.
class GpsHudSettingsSection extends StatefulWidget {
  const GpsHudSettingsSection({super.key});

  @override
  State<GpsHudSettingsSection> createState() => _GpsHudSettingsSectionState();
}

class _GpsHudSettingsSectionState extends State<GpsHudSettingsSection> {
  final GpsHudPrefs _prefs = GpsHudPrefs.instance;

  @override
  void initState() {
    super.initState();
    _prefs.load();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionHeader('MAP'),
        Material(
          color: Colors.grey[800],
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: ListenableBuilder(
            listenable: _prefs,
            builder: (context, _) => SwitchListTile(
              key: const Key('settings-gps-hud-toggle'),
              secondary: const Icon(Icons.gps_fixed, color: Colors.white70),
              title: const Text(
                'GPS Panel',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: const Text(
                'Coordinates, accuracy, altitude and signal by the compass',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
              activeThumbColor: Colors.orangeAccent,
              value: _prefs.visible,
              onChanged: (v) => _prefs.setVisible(v),
            ),
          ),
        ),
      ],
    );
  }
}


/// Hike calorie profile settings: body weight, default pack weight, and
/// default terrain factor, formatted in the user's [Units].
class HikeCalorieSettingsSection extends StatelessWidget {
  const HikeCalorieSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final units = context.units;
    final profile = context.hikeCalorieProfile;
    final cubit = context.maybeHikeCaloriePrefsCubit;

    final bodyLabel = profile.hasCustomBodyWeight
        ? units.weightFromKg(profile.effectiveBodyWeightKg)
        : 'Default (${units.weightFromKg(HikeCalorieProfile.defaultBodyWeightKg)})';
    final packLabel = units.weightFromKg(
      profile.effectivePackWeightKg,
      decimals: 1,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionHeader('HIKE CALORIES'),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: Colors.grey[800],
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Body & Pack Weight',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('settings-hike-calories-edit'),
                    onPressed: cubit == null
                        ? null
                        : () async {
                            final updated =
                                await showHikeCalorieProfileDialog(
                                  context,
                                  initial: profile,
                                );
                            if (updated != null) {
                              await cubit.update(updated);
                            }
                          },
                    child: const Text(
                      'Edit',
                      style: TextStyle(color: Colors.orangeAccent),
                    ),
                  ),
                ],
              ),
              Text(
                'Body: $bodyLabel  •  Pack: $packLabel',
                key: const ValueKey('settings-hike-calories-summary'),
                style: TextStyle(
                  color: profile.hasCustomBodyWeight
                      ? Colors.white70
                      : Colors.amberAccent,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Terrain: ${profile.terrain.label} (η = ${profile.terrain.factor.toStringAsFixed(1)})',
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
              if (!profile.hasCustomBodyWeight) ...[
                const SizedBox(height: 6),
                const Text(
                  'Set your weight for better calorie accuracy.',
                  style: TextStyle(color: Colors.amberAccent, fontSize: 12),
                ),
              ],
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('settings-hike-calories-info'),
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(
                    Icons.info_outline,
                    size: 16,
                    color: Colors.tealAccent,
                  ),
                  label: const Text(
                    'How calories are calculated',
                    style: TextStyle(color: Colors.tealAccent, fontSize: 12.5),
                  ),
                  onPressed: () => showHikeCalorieInfoSheet(context),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}


/// Exact wording of the Low Power Mode confirmation dialog.
const String kLowPowerDialogTitle = 'Turn on Low Power Mode?';
const String kLowPowerDialogIntro =
    'Low Power Mode trades some performance for longer battery life. '
    'Here is what changes:';
const List<String> kLowPowerDialogEffects = [
  'GPS updates less often (every 20 m instead of 5 m on the map, and every '
      '15 m instead of 2 m while recording a hike), so your position and '
      'hike track are less precise. Hike distance and calories may be '
      'slightly less accurate.',
  'The compass responds more slowly (about once a second).',
  'The GPS panel refreshes every 20 seconds instead of every 5 while you '
      'stand still.',
  'The wind animation runs at a lower frame rate.',
];
const String kLowPowerDialogBenefit =
    'In return, your phone uses less battery, which helps on long days '
    'outdoors.';
const String kLowPowerToggleSubtitle =
    'Saves battery: GPS updates less often, so tracking is less precise and '
    'hike distance and calories are slightly less accurate.';

/// Asks the user to confirm turning Low Power Mode on. Returns true only
/// when "Turn on" is tapped.
Future<bool> confirmLowPowerMode(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('low-power-confirm-dialog'),
      backgroundColor: Colors.grey[850],
      title: const Text(
        kLowPowerDialogTitle,
        style: TextStyle(color: Colors.white),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              kLowPowerDialogIntro,
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 10),
            for (final e in kLowPowerDialogEffects)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('•  ', style: TextStyle(color: Colors.white70)),
                    Expanded(
                      child: Text(
                        e,
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            const Text(
              kLowPowerDialogBenefit,
              style: TextStyle(
                color: Colors.lightGreenAccent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('low-power-confirm-cancel'),
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
        ),
        FilledButton(
          key: const Key('low-power-confirm-turn-on'),
          style: FilledButton.styleFrom(
            backgroundColor: Colors.orangeAccent,
            foregroundColor: Colors.black,
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Turn on'),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Low Power Mode toggle. Turning it on asks for confirmation first;
/// turning it off applies immediately. Applies live and is remembered.
class LowPowerSettingsSection extends StatefulWidget {
  const LowPowerSettingsSection({super.key});

  @override
  State<LowPowerSettingsSection> createState() =>
      _LowPowerSettingsSectionState();
}

class _LowPowerSettingsSectionState extends State<LowPowerSettingsSection> {
  final LowPowerPrefs _prefs = LowPowerPrefs.instance;

  @override
  void initState() {
    super.initState();
    _prefs.load();
  }

  Future<void> _onChanged(bool value) async {
    if (!value) {
      await _prefs.setEnabled(false);
      return;
    }
    final ok = await confirmLowPowerMode(context);
    if (ok) await _prefs.setEnabled(true);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionHeader('BATTERY'),
        Material(
          color: Colors.grey[800],
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: ListenableBuilder(
            listenable: _prefs,
            builder: (context, _) => SwitchListTile(
              key: const Key('settings-low-power-toggle'),
              secondary: const Icon(Icons.eco, color: Colors.lightGreenAccent),
              title: const Text(
                'Low Power Mode',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: const Text(
                kLowPowerToggleSubtitle,
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
              activeThumbColor: Colors.orangeAccent,
              value: _prefs.enabled,
              onChanged: _onChanged,
            ),
          ),
        ),
      ],
    );
  }
}


/// Coordinate format for the GPS panel and waypoint details.
class CoordinateFormatSettingsSection extends StatefulWidget {
  const CoordinateFormatSettingsSection({super.key});

  @override
  State<CoordinateFormatSettingsSection> createState() =>
      _CoordinateFormatSettingsSectionState();
}

class _CoordinateFormatSettingsSectionState
    extends State<CoordinateFormatSettingsSection> {
  final CoordinateFormatPrefs _prefs = CoordinateFormatPrefs.instance;

  @override
  void initState() {
    super.initState();
    _prefs.load();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionHeader('COORDINATES'),
        ListenableBuilder(
          listenable: _prefs,
          builder: (context, _) => _UnitsRow(
            title: 'Coordinate format',
            subtitle:
                'GPS panel and waypoint details. Long-press coordinates to switch.',
            control: _UnitToggle<CoordinateFormat>(
              keyPrefix: 'coordinate-format',
              values: CoordinateFormat.values,
              selected: _prefs.format,
              nameOf: (f) => f.name,
              labelOf: (f) => f.label,
              onChanged: _prefs.setFormat,
            ),
          ),
        ),
      ],
    );
  }
}
