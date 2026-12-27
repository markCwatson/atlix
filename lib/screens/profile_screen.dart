import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_picker/image_picker.dart';

import '../blocs/profile_cubit.dart';
import '../blocs/shotgun_pattern_cubit.dart';
import '../blocs/subscription_cubit.dart';
import '../models/ballistics_catalog.dart';
import '../models/calibration_record.dart';
import '../models/rifle_profile.dart';
import '../models/shotgun_setup.dart';
import '../models/weapon_profile.dart';
import '../services/shotgun_service.dart';
import '../widgets/calibration_setup_sheet.dart';
import 'calibration_result_screen.dart';
import '../widgets/app_notification.dart';
import '../widgets/ballistics_preset_sheet.dart';

/// The two-class pattern:
/// Flutter rebuilds widgets frequently, but state needs to persist across
/// rebuilds. The StatefulWidget is recreated on every rebuild (it's cheap),
/// but the State object is created once and sticks around. This separation
/// lets Flutter be efficient while you keep mutable state safe.

class ProfileScreen extends StatefulWidget {
  final WeaponProfile? editProfile;
  final int? editIndex;
  const ProfileScreen({super.key, this.editProfile, this.editIndex});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _formKey = GlobalKey<FormState>();

  // ── Weapon type ──
  WeaponType _weaponType = WeaponType.rifle;

  // ── Shared ──
  late TextEditingController _name;

  // ── Rifle fields ──
  /// Custom calibre name (only used when [_customCaliber] is set).
  late TextEditingController _caliber;

  /// Custom bullet diameter in inches (only used for a custom calibre).
  late TextEditingController _customDiameter;

  /// Selected catalog cartridge; drives bullet diameter. Null = custom.
  CaliberSpec? _caliberSpec;
  bool _customCaliber = false;

  /// Set when a legacy profile's free-text calibre matched no catalog
  /// cartridge and the diameter shown is the old estimate.
  bool _legacyDiameterEstimate = false;

  /// Chamberings of the last picked rifle preset (listed first in the
  /// calibre picker).
  Set<String> _rifleChamberings = const {};

  /// Cartridge the ammunition values were entered/picked for. When the
  /// calibre changes away from it, an inline hint asks to pick a matching
  /// load. Null = unknown (custom calibre).
  String? _ammoCaliberId;
  String? _ammoCaliberName;
  String _ammoTextSnapshot = '';
  String? _rifleChamberingsLabel;
  late TextEditingController _barrelLength;
  late TextEditingController _twistRate;
  late TextEditingController _sightHeight;
  late TextEditingController _zeroDistance;
  late TextEditingController _clickValue;
  late TextEditingController _muzzleVelocity;
  late TextEditingController _bulletWeight;
  late TextEditingController _bc;
  DragModel _dragModel = DragModel.g1;

  // ── Shotgun fields ──
  Gauge _gauge = Gauge.g12;
  late TextEditingController _sgBarrelLength;
  ChokeType _chokeType = ChokeType.modified;
  late TextEditingController _loadName;
  ShotCategory _shotCategory = ShotCategory.lead;
  ShotSize _shotSize = ShotSize.s6;
  late TextEditingController _pelletCount;
  late TextEditingController _sgMuzzleVelocity;
  WadType _wadType = WadType.plastic;
  AmmoSpreadClass _ammoSpreadClass = AmmoSpreadClass.standard;
  GameTarget _gameTarget = GameTarget.defaultForShot(ShotSize.s6);
  // Once the user picks a game target, changing shot size no longer resets it.
  bool _gameTargetChosen = false;

  // ── Calibration state ──
  CalibrationRecord? _calibrationRecord;
  bool _calibrating = false;

  // ── Preset prefill ──
  /// Name the form started with (or last set by a preset); a preset may
  /// replace the name only while it still equals this.
  String _autoName = '';
  String? _prefillNote;

  @override
  void initState() {
    super.initState();
    final edit = widget.editProfile;
    if (edit is ShotgunSetup) {
      _loadExistingCalibration(edit.id);
    }

    if (edit is ShotgunSetup) {
      _weaponType = WeaponType.shotgun;
      _name = TextEditingController(text: edit.name);
      _gauge = edit.gauge;
      _sgBarrelLength = TextEditingController(
        text: edit.barrelLengthInches.toString(),
      );
      _chokeType = edit.chokeType;
      _loadName = TextEditingController(text: edit.loadName);
      _shotCategory = edit.shotCategory;
      _shotSize = edit.shotSize;
      _pelletCount = TextEditingController(text: edit.pelletCount.toString());
      _sgMuzzleVelocity = TextEditingController(
        text: edit.muzzleVelocityFps.toString(),
      );
      _wadType = edit.wadType;
      _ammoSpreadClass = edit.ammoSpreadClass;
      _gameTarget = edit.gameTarget;
      // Init blank rifle controllers (unused but must exist)
      _initBlankRifleControllers();
    } else if (edit is RifleProfile) {
      _weaponType = WeaponType.rifle;
      _name = TextEditingController(text: edit.name);
      _initRifleControllers(edit);
      // Init shotgun controllers to defaults (unused but must exist)
      _initShotgunControllers(ShotgunSetup.default12gaMod());
    } else {
      _weaponType = WeaponType.rifle;
      _name = TextEditingController();
      _initBlankRifleControllers();
      // Init shotgun controllers to defaults (unused but must exist)
      _initShotgunControllers(ShotgunSetup.default12gaMod());
    }
    _autoName = widget.editProfile == null ? _name.text : '';
    _ammoTextSnapshot = _ammoText;
    _bulletWeight.addListener(_onAmmoEdited);
    _bc.addListener(_onAmmoEdited);
    _muzzleVelocity.addListener(_onAmmoEdited);
    // Re-evaluate "can calibrate" when load text fields change.
    _loadName.addListener(_onLoadTextChanged);
    _pelletCount.addListener(_onLoadTextChanged);
  }

  String get _ammoText =>
      '${_bulletWeight.text}|${_bc.text}|${_muzzleVelocity.text}';

  /// The user typed new ammo values: they now belong to the current calibre.
  void _onAmmoEdited() {
    final t = _ammoText;
    if (t == _ammoTextSnapshot) return; // selection/focus only
    _ammoTextSnapshot = t;
    if (_ammoMismatch && mounted) {
      setState(_markAmmoForCurrentCaliber);
    }
  }

  void _markAmmoForCurrentCaliber() {
    _ammoCaliberId = _customCaliber ? null : _caliberSpec?.id;
    _ammoCaliberName = _customCaliber ? _caliber.text : _caliberSpec?.name;
  }

  /// Ammo values were set for a different cartridge than the one selected.
  bool get _ammoMismatch {
    final current = _customCaliber ? null : _caliberSpec?.id;
    if (_ammoCaliberId == null && _ammoCaliberName == null) return false;
    if (current == null && _ammoCaliberId == null) return false;
    return current != _ammoCaliberId;
  }

  /// Text of the "ammo is for another calibre" hint (null when none).
  String? get ammoCaliberHint {
    if (!_ammoMismatch) return null;
    final now = _customCaliber
        ? (_caliber.text.trim().isEmpty ? 'this calibre' : _caliber.text.trim())
        : _caliberSpec!.name;
    return 'Ammo below was set for ${_ammoCaliberName ?? 'another calibre'}. '
        'Pick a factory load or check bullet weight, BC and velocity for $now.';
  }

  void _onLoadTextChanged() {
    if (mounted) setState(() {});
  }

  void _initBlankRifleControllers() {
    _caliberSpec = null;
    _ammoCaliberId = null;
    _ammoCaliberName = null;
    _customCaliber = false;
    _legacyDiameterEstimate = false;
    _caliber = TextEditingController();
    _customDiameter = TextEditingController();
    _barrelLength = TextEditingController();
    _twistRate = TextEditingController();
    _sightHeight = TextEditingController();
    _zeroDistance = TextEditingController();
    _clickValue = TextEditingController();
    _muzzleVelocity = TextEditingController();
    _bulletWeight = TextEditingController();
    _bc = TextEditingController();
    _dragModel = DragModel.g1;
  }

  void _initRifleControllers(RifleProfile p) {
    final spec = p.caliberSpec;
    _caliberSpec = spec;
    _ammoCaliberId = spec?.id;
    _ammoCaliberName = spec?.name ?? p.caliber;
    _customCaliber = spec == null;
    _caliber = TextEditingController(text: spec == null ? p.caliber : '');
    final d = p.customBulletDiameterInches;
    _legacyDiameterEstimate = spec == null && d == null;
    _customDiameter = TextEditingController(
      text: spec != null
          ? ''
          : (d ?? RifleProfile.bulletDiameterForCaliber(p.caliber))
                .toStringAsFixed(3),
    );
    _barrelLength = TextEditingController(
      text: p.barrelLengthInches.toString(),
    );
    _twistRate = TextEditingController(text: p.twistRateInches.toString());
    _sightHeight = TextEditingController(text: p.sightHeightInches.toString());
    _zeroDistance = TextEditingController(text: p.zeroDistanceYards.toString());
    _clickValue = TextEditingController(text: p.clickValueMoa.toString());
    _muzzleVelocity = TextEditingController(
      text: p.muzzleVelocityFps.toString(),
    );
    _bulletWeight = TextEditingController(
      text: p.bulletWeightGrains.toString(),
    );
    _bc = TextEditingController(text: p.ballisticCoefficient.toString());
    _dragModel = p.dragModel;
  }

  void _initShotgunControllers(ShotgunSetup s) {
    _sgBarrelLength = TextEditingController(
      text: s.barrelLengthInches.toString(),
    );
    _loadName = TextEditingController(text: s.loadName);
    _pelletCount = TextEditingController(text: s.pelletCount.toString());
    _sgMuzzleVelocity = TextEditingController(
      text: s.muzzleVelocityFps.toString(),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _caliber.dispose();
    _customDiameter.dispose();
    _bulletWeight.removeListener(_onAmmoEdited);
    _bc.removeListener(_onAmmoEdited);
    _muzzleVelocity.removeListener(_onAmmoEdited);
    _barrelLength.dispose();
    _twistRate.dispose();
    _sightHeight.dispose();
    _zeroDistance.dispose();
    _clickValue.dispose();
    _muzzleVelocity.dispose();
    _bulletWeight.dispose();
    _bc.dispose();
    _sgBarrelLength.dispose();
    _loadName.dispose();
    _pelletCount.dispose();
    _sgMuzzleVelocity.dispose();
    super.dispose();
  }

  /// The saved shotgun profile being edited (null for a new profile).
  ShotgunSetup? get _savedShotgun {
    final e = widget.editProfile;
    return e is ShotgunSetup ? e : null;
  }

  /// Shotgun built from the current (possibly unsaved) form values.
  ShotgunSetup _formShotgun() => ShotgunSetup(
    id: widget.editProfile?.id,
    name: _name.text.trim(),
    gauge: _gauge,
    barrelLengthInches: double.tryParse(_sgBarrelLength.text) ?? 28,
    chokeType: _chokeType,
    loadName: _loadName.text.trim(),
    shotCategory: _shotCategory,
    shotSize: _shotSize,
    pelletCount: int.tryParse(_pelletCount.text) ?? 0,
    muzzleVelocityFps: double.tryParse(_sgMuzzleVelocity.text) ?? 1300,
    wadType: _wadType,
    ammoSpreadClass: _ammoSpreadClass,
    gameTarget: _gameTarget,
  );

  /// Calibration needs a saved profile whose load/choke matches the form,
  /// so a photo can never be attached to an unsaved id or the wrong load.
  bool get _canCalibrate {
    final saved = _savedShotgun;
    return saved != null &&
        saved.calibrationFingerprint == _formShotgun().calibrationFingerprint;
  }

  String? get _calibrateHint {
    if (_savedShotgun == null) {
      return 'Save this shotgun profile first to calibrate.';
    }
    if (!_canCalibrate) {
      return 'Save your load/choke changes first to calibrate.';
    }
    return null;
  }

  bool get _calibrationStale {
    final rec = _calibrationRecord;
    final saved = _savedShotgun;
    return rec != null &&
        saved != null &&
        rec.isStaleFor(saved.calibrationFingerprint);
  }

  /// When a calibrated profile's load/choke changes, ask what to do with the
  /// old calibration. Returns false to abort the save.
  Future<bool> _resolveCalibrationOnLoadChange(ShotgunSetup next) async {
    final saved = _savedShotgun;
    final rec = _calibrationRecord;
    if (saved == null || rec == null) return true;
    if (saved.calibrationFingerprint == next.calibrationFingerprint) {
      return true;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.grey[900],
        title: const Text(
          'Load or choke changed',
          style: TextStyle(color: Colors.white),
        ),
        content: const Text(
          'This profile\'s calibration was measured with the previous '
          'load/choke. Clear it and re-calibrate, or keep it (it will be '
          'marked stale)?',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'keep'),
            child: const Text('Keep (stale)'),
          ),
          TextButton(
            key: const Key('clear-stale-calibration'),
            onPressed: () => Navigator.pop(ctx, 'clear'),
            child: const Text(
              'Clear calibration',
              style: TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );
    if (choice == null || choice == 'cancel') return false;
    if (choice == 'clear') {
      await ShotgunService().deleteCalibration(saved.id);
      if (mounted) setState(() => _calibrationRecord = null);
    }
    return true;
  }

  Future<void> _loadExistingCalibration(String setupId) async {
    final saved = _savedShotgun;
    final record = saved != null && saved.id == setupId
        ? await ShotgunService().loadCalibrationFor(saved)
        : await ShotgunService().loadCalibration(setupId);
    if (mounted && record != null) {
      setState(() => _calibrationRecord = record);
    }
  }

  Future<void> _runCalibration() async {
    final isPro = context.read<SubscriptionCubit>().isPro;
    if (!isPro) {
      AppNotification.warning(context, 'Upgrade to Pro to calibrate');
      return;
    }

    // Calibration is locked to the *saved* profile: it is keyed by that
    // profile's id and stamped with its load/choke fingerprint.
    final saved = _savedShotgun;
    if (saved == null || !_canCalibrate) return;

    final config = await CalibrationSetupSheet.show(context, saved);
    if (config == null || !mounted) return;
    final source = config.source;
    final sheetSize = config.sheetSizeInches;
    final calibDist = config.distanceYards;

    final picker = ImagePicker();
    final xFile = await picker.pickImage(
      source: source,
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 90,
    );
    if (xFile == null || !mounted) return;

    setState(() => _calibrating = true);

    final cubit = context.read<ShotgunPatternCubit>();
    final setup = saved;

    await cubit.analyzePhoto(
      imageFile: File(xFile.path),
      setup: setup,
      distanceYards: calibDist,
      sheetSizeInches: sheetSize,
    );

    if (!mounted) return;
    setState(() => _calibrating = false);

    final state = cubit.state;
    if (state is CalibrationReady) {
      final accepted = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => BlocProvider.value(
            value: cubit,
            child: CalibrationResultScreen(
              session: state.session,
              before: state.before,
              after: state.after,
              setup: setup,
              distanceYards: calibDist,
              rectifiedImageBytes: state.rectifiedImage,
            ),
          ),
        ),
      );
      if (accepted == true) {
        if (mounted) await _loadExistingCalibration(setup.id);
      } else {
        await cubit.cancelCalibration();
      }
    } else if (state is CalibrationError) {
      await cubit.cancelCalibration();
      if (mounted) {
        AppNotification.error(context, state.message);
      }
    }
  }

  static String _num(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  Future<void> _pickRiflePreset() async {
    final catalog = await BallisticsCatalog.load();
    if (!mounted) return;
    final preset = await RiflePresetSheet.show(context, catalog);
    if (preset == null || !mounted) return;
    applyRiflePreset(preset, catalog: catalog);
  }

  Future<void> _pickCaliber() async {
    final catalog = await BallisticsCatalog.load();
    if (!mounted) return;
    final pick = await CaliberPickerSheet.show(
      context,
      calibers: catalog.calibers,
      preferredIds: _rifleChamberings,
      preferredLabel: _rifleChamberingsLabel,
      selectedId: _customCaliber ? null : _caliberSpec?.id,
    );
    if (pick == null || !mounted) return;
    applyCaliberPick(pick);
  }

  /// Apply a calibre picker result. A catalog cartridge locks the bullet
  /// diameter to its spec; "Custom" requires a name and a valid diameter.
  void applyCaliberPick(CaliberPick pick) {
    setState(() {
      _legacyDiameterEstimate = false;
      if (pick.custom) {
        if (!_customCaliber && _caliberSpec != null) {
          _caliber.text = '';
          _customDiameter.text = '';
        }
        _customCaliber = true;
        _caliberSpec = null;
      } else {
        _customCaliber = false;
        _caliberSpec = pick.spec;
        if (_twistRate.text.trim().isEmpty) {
          _twistRate.text = _num(pick.spec!.defaultTwistIn);
        }
      }
    });
  }

  Future<void> _pickAmmoPreset() async {
    final catalog = await BallisticsCatalog.load();
    if (!mounted) return;
    final preset = await AmmoPresetSheet.show(
      context,
      catalog,
      caliberId: _caliberSpec?.id,
    );
    if (preset == null || !mounted) return;
    applyAmmoPreset(preset);
  }

  /// Prefill rifle fields from a preset. Every field stays editable.
  void applyRiflePreset(RiflePreset p, {BallisticsCatalog? catalog}) {
    setState(() {
      final cal = p.caliber;
      // Every chambering of this make/model in the catalog, for the picker.
      final same = (catalog?.rifles ?? const <RiflePreset>[]).where(
        (r) => r.make == p.make && r.model == p.model,
      );
      _rifleChamberings = {p.caliberId, ...same.map((r) => r.caliberId)};
      _rifleChamberingsLabel = p.displayName;
      final name = '${p.displayName} · ${cal?.name ?? p.caliberId}';
      final trimmed = _name.text.trim();
      if (trimmed.isEmpty || trimmed == _autoName.trim()) {
        _name.text = name;
        _autoName = name;
      }
      if (cal != null) {
        _caliberSpec = cal;
        _customCaliber = false;
        _legacyDiameterEstimate = false;
      }
      _barrelLength.text = _num(p.barrelLengthIn);
      _twistRate.text = _num(p.twistRateIn);
      _sightHeight.text = _num(p.defaultSightHeightIn);
      _prefillNote =
          'Prefilled from ${p.displayName} (${_num(p.barrelLengthIn)}" barrel, '
          '1:${_num(p.twistRateIn)}" twist). All fields remain editable - '
          'measure your actual sight height.';
    });
  }

  /// Prefill ammunition fields from a factory load. Uses the G7 BC only when
  /// the maker publishes one and G7 is already selected; otherwise G1.
  void applyAmmoPreset(AmmoPreset a) {
    setState(() {
      final cal = a.caliber;
      if (cal != null && (_customCaliber || _caliberSpec?.id != cal.id)) {
        _caliberSpec = cal;
        _customCaliber = false;
        _legacyDiameterEstimate = false;
      }
      _ammoCaliberId = cal?.id ?? _caliberSpec?.id;
      _ammoCaliberName = cal?.name ?? _caliberSpec?.name;
      _bulletWeight.text = _num(a.bulletWeightGr);
      _muzzleVelocity.text = _num(a.muzzleVelocityFps);
      if (_dragModel == DragModel.g7 && a.bcG7 != null) {
        _bc.text = a.bcG7.toString();
      } else {
        _dragModel = DragModel.g1;
        _bc.text = a.bcG1.toString();
      }
      final barrel = a.testBarrelIn != null
          ? ' (${_num(a.testBarrelIn!)}" test barrel)'
          : '';
      _prefillNote =
          'Prefilled from ${a.displayName}$barrel. All fields remain '
          'editable - update muzzle velocity if chronographed.';
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final WeaponProfile profile;
    if (_weaponType == WeaponType.rifle) {
      profile = RifleProfile(
        id: widget.editProfile?.id,
        name: _name.text.trim(),
        caliber: _customCaliber ? _caliber.text.trim() : _caliberSpec!.name,
        caliberId: _customCaliber ? null : _caliberSpec!.id,
        customBulletDiameterInches: _customCaliber
            ? RifleProfile.parseBulletDiameter(_customDiameter.text)
            : null,
        barrelLengthInches: double.parse(_barrelLength.text),
        twistRateInches: double.parse(_twistRate.text),
        sightHeightInches: double.parse(_sightHeight.text),
        zeroDistanceYards: double.parse(_zeroDistance.text),
        clickValueMoa: double.parse(_clickValue.text),
        muzzleVelocityFps: double.parse(_muzzleVelocity.text),
        bulletWeightGrains: double.parse(_bulletWeight.text),
        ballisticCoefficient: double.parse(_bc.text),
        dragModel: _dragModel,
      );
    } else {
      profile = ShotgunSetup(
        id: widget.editProfile?.id,
        name: _name.text.trim(),
        gauge: _gauge,
        barrelLengthInches: double.parse(_sgBarrelLength.text),
        chokeType: _chokeType,
        loadName: _loadName.text.trim(),
        shotCategory: _shotCategory,
        shotSize: _shotSize,
        pelletCount: int.parse(_pelletCount.text),
        muzzleVelocityFps: double.parse(_sgMuzzleVelocity.text),
        wadType: _wadType,
        ammoSpreadClass: _ammoSpreadClass,
        gameTarget: _gameTarget,
      );
    }

    if (profile is ShotgunSetup &&
        !await _resolveCalibrationOnLoadChange(profile)) {
      return;
    }
    if (!mounted) return;
    final cubit = context.read<ProfileCubit>();
    if (widget.editProfile != null) {
      // Save back to *this* profile (by id / index), never the active slot.
      await cubit.save(profile, index: widget.editIndex);
    } else {
      await cubit.add(profile);
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.editProfile != null;
    return Scaffold(
      backgroundColor: Colors.grey[900],
      appBar: AppBar(
        title: Text(
          _weaponType == WeaponType.rifle ? 'Rifle Profile' : 'Shotgun Setup',
        ),
        backgroundColor: Colors.grey[850],
        foregroundColor: Colors.white,
        actions: [
          TextButton(
            onPressed: _save,
            child: const Text(
              'SAVE',
              style: TextStyle(color: Colors.orangeAccent),
            ),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Weapon type selector — locked when editing
            if (!isEditing) ...[
              Row(
                children: [
                  const Text('Type: ', style: TextStyle(color: Colors.white70)),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('Rifle'),
                    selected: _weaponType == WeaponType.rifle,
                    onSelected: (_) {
                      if (_weaponType != WeaponType.rifle) {
                        setState(() {
                          _weaponType = WeaponType.rifle;
                          if (_name.text == '12 ga Modified — #6 Lead') {
                            _name.text = '';
                          }
                        });
                      }
                    },
                    selectedColor: Colors.orangeAccent,
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('Shotgun'),
                    selected: _weaponType == WeaponType.shotgun,
                    onSelected: (_) {
                      if (_weaponType != WeaponType.shotgun) {
                        setState(() {
                          _weaponType = WeaponType.shotgun;
                          if (_name.text.isEmpty ||
                              _name.text ==
                                  'Tikka T3X Varmint - Federal 175 Matchking') {
                            _name.text = '12 ga Modified — #6 Lead';
                          }
                        });
                      }
                    },
                    selectedColor: Colors.orangeAccent,
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],

            _field('Name', _name),

            if (_weaponType == WeaponType.rifle) ..._rifleFields(),
            if (_weaponType == WeaponType.shotgun) ..._shotgunFields(),
          ],
        ),
      ),
    );
  }

  List<Widget> _rifleFields() {
    return [
      const SizedBox(height: 4),
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('pick-rifle-preset'),
              icon: const Icon(Icons.list_alt, size: 18),
              label: const Text('Pick Rifle Preset'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.orangeAccent,
                side: const BorderSide(color: Colors.orangeAccent),
              ),
              onPressed: _pickRiflePreset,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('pick-ammo-preset'),
              icon: const Icon(Icons.inventory_2_outlined, size: 18),
              label: const Text('Pick Factory Ammo'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.orangeAccent,
                side: const BorderSide(color: Colors.orangeAccent),
              ),
              onPressed: _pickAmmoPreset,
            ),
          ),
        ],
      ),
      if (_prefillNote != null)
        Container(
          key: const Key('prefill-note'),
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.orangeAccent.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: Colors.orangeAccent.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.info_outline,
                color: Colors.orangeAccent,
                size: 16,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _prefillNote!,
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      const SizedBox(height: 16),
      _section('RIFLE'),
      _caliberField(),
      _field('Barrel length (in)', _barrelLength, numeric: true),
      _field('Twist rate (1:X in)', _twistRate, numeric: true),
      _field('Sight height (in)', _sightHeight, numeric: true),
      _field('Zero distance (yds)', _zeroDistance, numeric: true),
      _field('Click value (MOA)', _clickValue, numeric: true),

      const SizedBox(height: 24),
      _section('AMMUNITION'),
      if (ammoCaliberHint != null)
        Container(
          key: const Key('ammo-caliber-hint'),
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.orangeAccent.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: Colors.orangeAccent.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                color: Colors.orangeAccent,
                size: 16,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  ammoCaliberHint!,
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      _field('Muzzle velocity (fps)', _muzzleVelocity, numeric: true),
      _field('Bullet weight (gr)', _bulletWeight, numeric: true),
      _field('Ballistic coefficient', _bc, numeric: true),
      const SizedBox(height: 12),
      Row(
        children: [
          const Text('Drag model: ', style: TextStyle(color: Colors.white70)),
          const SizedBox(width: 8),
          ChoiceChip(
            label: const Text('G1'),
            selected: _dragModel == DragModel.g1,
            onSelected: (_) => setState(() => _dragModel = DragModel.g1),
            selectedColor: Colors.orangeAccent,
          ),
          const SizedBox(width: 8),
          ChoiceChip(
            label: const Text('G7'),
            selected: _dragModel == DragModel.g7,
            onSelected: (_) => setState(() => _dragModel = DragModel.g7),
            selectedColor: Colors.orangeAccent,
          ),
        ],
      ),
    ];
  }

  List<Widget> _shotgunFields() {
    return [
      _section('HUNTING'),
      _enumChips<GameTarget>(
        'Game target',
        GameTarget.values,
        _gameTarget,
        (v) => v.label,
        (v) => setState(() {
          _gameTarget = v;
          _gameTargetChosen = true;
        }),
      ),

      const SizedBox(height: 24),
      _section('GUN'),
      _enumChips<Gauge>(
        'Gauge',
        Gauge.values,
        _gauge,
        (v) => v.label,
        (v) => setState(() {
          _gauge = v;
          _pelletCount.text = ShotgunSetup.estimatePelletCount(
            v,
            _shotSize,
          ).toString();
        }),
      ),
      _field('Barrel length (in)', _sgBarrelLength, numeric: true),

      const SizedBox(height: 24),
      _section('CHOKE'),
      _enumChips<ChokeType>(
        'Choke',
        ChokeType.values,
        _chokeType,
        (v) => v.label,
        (v) => setState(() => _chokeType = v),
      ),

      const SizedBox(height: 24),
      _section('LOAD'),
      _field('Load name', _loadName),
      _enumChips<ShotCategory>(
        'Shot material',
        ShotCategory.values,
        _shotCategory,
        (v) => v.label,
        (v) => setState(() => _shotCategory = v),
      ),
      const SizedBox(height: 12),
      _enumChips<ShotSize>(
        'Shot size',
        ShotSize.values,
        _shotSize,
        (v) => v.label,
        (v) => setState(() {
          _shotSize = v;
          if (!_gameTargetChosen && widget.editProfile == null) {
            _gameTarget = GameTarget.defaultForShot(v);
          }
          _pelletCount.text = ShotgunSetup.estimatePelletCount(
            _gauge,
            v,
          ).toString();
        }),
      ),
      const SizedBox(height: 12),
      _field('Pellet count', _pelletCount, numeric: true, integer: true),
      _field('Muzzle velocity (fps)', _sgMuzzleVelocity, numeric: true),
      const SizedBox(height: 12),
      _enumChips<WadType>(
        'Wad type',
        WadType.values,
        _wadType,
        (v) => v.label,
        (v) => setState(() => _wadType = v),
      ),
      const SizedBox(height: 12),
      _enumChips<AmmoSpreadClass>(
        'Spread class',
        AmmoSpreadClass.values,
        _ammoSpreadClass,
        (v) => v.label,
        (v) => setState(() => _ammoSpreadClass = v),
      ),

      // ── Calibration ──
      const SizedBox(height: 24),
      _section('CALIBRATION'),
      if (_calibrationRecord != null) ...[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.green.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.green.withValues(alpha: 0.4)),
          ),
          child: Row(
            children: [
              const Icon(Icons.check_circle, color: Colors.green, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _calibrationStale
                          ? 'Calibration stale — measured with a different load/choke'
                          : 'Calibrated',
                      style: TextStyle(
                        color: _calibrationStale ? Colors.orange : Colors.green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      '${_calibrationRecord!.sampleCount} sample(s)  ·  '
                      '${(_calibrationRecord!.aggregateConfidence * 100).round()}% confidence  ·  '
                      'spread ×${_calibrationRecord!.sigmaMultiplier.toStringAsFixed(2)}',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(
                  Icons.delete_outline,
                  color: Colors.red,
                  size: 20,
                ),
                tooltip: 'Clear calibration',
                onPressed: () async {
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (_) => AlertDialog(
                      backgroundColor: Colors.grey[900],
                      title: const Text(
                        'Clear calibration?',
                        style: TextStyle(color: Colors.white),
                      ),
                      content: const Text(
                        'Future pattern estimates will use default model values.',
                        style: TextStyle(color: Colors.white70),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('Cancel'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text(
                            'Clear',
                            style: TextStyle(color: Colors.red),
                          ),
                        ),
                      ],
                    ),
                  );
                  if (confirm == true) {
                    final profileId = widget.editProfile?.id ?? '';
                    await ShotgunService().deleteCalibration(profileId);
                    if (mounted) {
                      setState(() => _calibrationRecord = null);
                    }
                  }
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (_calibrating)
        const Center(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Column(
              children: [
                CircularProgressIndicator(color: Colors.orangeAccent),
                SizedBox(height: 8),
                Text(
                  'Analyzing pattern…',
                  style: TextStyle(color: Colors.white54),
                ),
              ],
            ),
          ),
        )
      else ...[
        if (_calibrateHint != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              _calibrateHint!,
              key: const Key('calibrate-hint'),
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            key: const Key('calibrate-button'),
            icon: const Icon(Icons.camera_alt, size: 18),
            label: Text(
              _calibrationRecord != null
                  ? 'Re-calibrate from Photo'
                  : 'Calibrate from Photo',
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.orangeAccent,
              side: const BorderSide(color: Colors.orangeAccent),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: _canCalibrate ? _runCalibration : null,
          ),
        ),
      ],
    ];
  }

  /// Structured calibre selector: tap to open the calibre picker. The bullet
  /// diameter is derived from the cartridge (locked) or, for a custom
  /// calibre, entered and range-checked.
  Widget _caliberField() {
    final spec = _customCaliber ? null : _caliberSpec;
    return FormField<CaliberSpec>(
      key: const Key('caliber-form-field'),
      validator: (_) =>
          !_customCaliber && _caliberSpec == null ? 'Pick a calibre' : null,
      builder: (state) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: const Key('caliber-picker'),
            onTap: _pickCaliber,
            child: InputDecorator(
              isEmpty: false,
              decoration: InputDecoration(
                labelText: 'Caliber',
                labelStyle: const TextStyle(color: Colors.white54),
                errorText: state.errorText,
                suffixIcon: const Icon(
                  Icons.arrow_drop_down,
                  color: Colors.white54,
                ),
                enabledBorder: const UnderlineInputBorder(
                  borderSide: BorderSide(color: Colors.white24),
                ),
              ),
              child: Text(
                spec?.name ??
                    (_customCaliber ? 'Custom calibre' : 'Pick a calibre'),
                key: const Key('caliber-value'),
                style: const TextStyle(color: Colors.white, fontSize: 16),
              ),
            ),
          ),
          if (spec != null)
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 12),
              child: Row(
                children: [
                  const Icon(
                    Icons.lock_outline,
                    color: Colors.white38,
                    size: 14,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Bullet diameter ${formatBulletDiameter(spec.bulletDiameterIn)}'
                      ' · ${spec.category} · from cartridge spec',
                      key: const Key('caliber-diameter'),
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (_customCaliber) ...[
            const SizedBox(height: 8),
            _field('Custom caliber name', _caliber),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextFormField(
                key: const Key('custom-diameter'),
                controller: _customDiameter,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'Bullet diameter (in)',
                  helperText: _legacyDiameterEstimate
                      ? 'Estimated from your old calibre text - confirm it'
                      : 'Inches, e.g. 0.224 or 0,224 (0.170-0.750)',
                  helperStyle: TextStyle(
                    color: _legacyDiameterEstimate
                        ? Colors.orangeAccent
                        : Colors.white38,
                  ),
                  labelStyle: const TextStyle(color: Colors.white54),
                  enabledBorder: const UnderlineInputBorder(
                    borderSide: BorderSide(color: Colors.white24),
                  ),
                  focusedBorder: const UnderlineInputBorder(
                    borderSide: BorderSide(color: Colors.orangeAccent),
                  ),
                ),
                validator: RifleProfile.validateCustomBulletDiameter,
              ),
            ),
          ],
          if (spec == null && !_customCaliber) const SizedBox(height: 12),
        ],
      ),
    );
  }

  Widget _section(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, top: 8),
      child: Text(
        title,
        style: const TextStyle(
          color: Colors.orangeAccent,
          fontSize: 13,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.5,
        ),
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    bool numeric = false,
    bool integer = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: controller,
        keyboardType: numeric
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        style: const TextStyle(color: Colors.white),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(color: Colors.white54),
          enabledBorder: const UnderlineInputBorder(
            borderSide: BorderSide(color: Colors.white24),
          ),
          focusedBorder: const UnderlineInputBorder(
            borderSide: BorderSide(color: Colors.orangeAccent),
          ),
        ),
        validator: (value) {
          if (value == null || value.trim().isEmpty) return 'Required';
          if (integer && int.tryParse(value) == null) return 'Invalid integer';
          if (numeric && !integer && double.tryParse(value) == null) {
            return 'Invalid number';
          }
          return null;
        },
      ),
    );
  }

  Widget _enumChips<T>(
    String label,
    List<T> values,
    T selected,
    String Function(T) labelOf,
    ValueChanged<T> onSelected,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: Colors.white54)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: values.map((v) {
            return ChoiceChip(
              label: Text(labelOf(v)),
              selected: v == selected,
              onSelected: (_) => onSelected(v),
              selectedColor: Colors.orangeAccent,
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}
