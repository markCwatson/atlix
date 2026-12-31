import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';

import '../../blocs/units_cubit.dart';
import '../../models/waypoint_colors.dart';
import '../../models/waypoint_folder.dart';
import '../../models/waypoint_types.dart';
import '../../services/elevation_service.dart';
import '../../services/measure_controller.dart' show ElevationLookup;
import '../../services/navigation_launcher.dart';
import '../../services/pin_directions_math.dart';
import '../../widgets/missing_photo_placeholder.dart';
import '../../widgets/waypoint_photo_gallery.dart';
import '../../services/stand_wind_service.dart';
import 'waypoint_pin_renderer.dart' show kWaypointAccent;

/// Follow-up map action requested from the waypoint editor for a hunting stand.
enum WaypointEditorAction {
  save,
  pickGoodWindsOnMap,
  setWalkInRoute,
  setParkingSpot,
}

/// What the user chose in the Add / Edit Waypoint sheet.
class WaypointEditResult {
  final String name;
  final String typeId;

  /// Description, or null when left empty.
  final String? note;

  /// A newly picked photo (temporary file from the camera or library) to
  /// attach, or null when the photo was not changed.
  final String? newPhotoPath;

  /// True when the user removed the waypoint's existing photo.
  final bool removePhoto;

  /// Trips the waypoint should belong to, or null when no trips were offered.
  final Set<String>? tripIds;

  /// Existing photos the user kept, in order.
  final List<String> keptPhotoPaths;

  /// Newly picked photos (temporary files) to add after [keptPhotoPaths].
  final List<String> newPhotoPaths;

  /// Chosen icon colour as "#RRGGBB" (null keeps the default orange).
  final String? colorHex;

  /// Chosen folder id, or null for Unfiled.
  final String? folderId;

  /// Tags assigned to the waypoint.
  final List<String> tags;
  /// Preferred 8-point compass wind directions (wind FROM) for stand/blind pins.
  final List<String> goodWinds;

  /// Follow-up action requested by the user (defaults to [WaypointEditorAction.save]).
  final WaypointEditorAction action;

  const WaypointEditResult({
    required this.name,
    required this.typeId,
    this.note,
    this.newPhotoPath,
    this.removePhoto = false,
    this.tripIds,
    this.keptPhotoPaths = const [],
    this.newPhotoPaths = const [],
    this.colorHex,
    this.folderId,
    this.tags = const [],
    this.goodWinds = const [],
    this.action = WaypointEditorAction.save,
  });

  /// True when the photo list differs from what the sheet opened with.
  bool photosChangedFrom(List<String> initial) =>
      newPhotoPaths.isNotEmpty ||
      keptPhotoPaths.length != initial.length ||
      !Iterable.generate(
        initial.length,
      ).every((i) => keptPhotoPaths[i] == initial[i]);
}

/// A trip offered in the waypoint sheet's "Add to trip" row.
class WaypointTripOption {
  final String id;
  final String name;
  const WaypointTripOption(this.id, this.name);
}

/// Picks a photo from [source]; returns the temporary file path or null.
typedef WaypointPhotoPicker = Future<String?> Function(ImageSource source);

Future<String?> _defaultPickPhoto(ImageSource source) async {
  final x = await ImagePicker().pickImage(
    source: source,
    maxWidth: 1920,
    imageQuality: 85,
  );
  return x?.path;
}

/// White glyph (selected) or light glyph (unselected) for a waypoint type.
class WaypointGlyph extends StatelessWidget {
  final WaypointType type;
  final double size;
  final Color color;

  const WaypointGlyph({
    super.key,
    required this.type,
    this.size = 28,
    this.color = Colors.white,
  });

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    type.asset,
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
  );
}

/// Round type button: filled accent when selected, outlined grey otherwise.
class WaypointTypeCell extends StatelessWidget {
  final String label;
  final bool selected;
  final Widget Function(Color color) glyph;
  final VoidCallback onTap;

  /// Fill of the selected circle (the waypoint's icon colour).
  final Color color;

  const WaypointTypeCell({
    super.key,
    required this.label,
    required this.selected,
    required this.glyph,
    required this.onTap,
    this.color = kWaypointAccent,
  });

  @override
  Widget build(BuildContext context) {
    return InkResponse(
      onTap: onTap,
      radius: 40,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected ? color : Colors.transparent,
              border: Border.all(
                color: selected
                    ? (WaypointColors.isLight(color) ? Colors.white54 : color)
                    : Colors.white24,
                width: 1.5,
              ),
            ),
            child: glyph(
              selected ? WaypointColors.glyphOn(color) : Colors.white70,
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 30,
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: selected ? Colors.white : Colors.white70,
                fontSize: 12,
                height: 1.15,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// onX-style "Add Waypoint" overlay: a top bar plus a bottom sheet that
/// expands from a Recently Used row to a searchable All Types grid.
///
/// The area between the bar and the sheet is left transparent so the map (and
/// the preview pin the caller drops on it) stays visible.
class WaypointEditorSheet extends StatefulWidget {
  final String title;
  final String initialName;
  final String initialTypeId;
  final List<String> recentTypeIds;
  final String saveLabel;

  /// Fires whenever the selected type changes (used to update the map pin).
  final ValueChanged<WaypointType>? onTypeChanged;

  /// Optional in-app directions handler. When set, tapping Directions closes
  /// the sheet and starts in-app directions in Atlix instead of launching an
  /// external maps app.
  final VoidCallback? onDirections;

  /// The waypoint's position. When set, the sheet offers Directions (Apple or
  /// Google Maps) without saving, and shows distance and bearing from the
  /// user's position ([userLatitude] / [userLongitude]) when that is known.
  final double? latitude;
  final double? longitude;
  final double? userLatitude;
  final double? userLongitude;

  /// Terrain elevation lookup for the metadata line (metres, null when
  /// unavailable). Defaults to [ElevationService]; injectable for tests.
  final ElevationLookup? elevationLookup;

  /// Existing description and photo (absolute path) when editing.
  final String? initialNote;
  final String? initialPhotoPath;

  /// Existing photos (absolute paths) when editing; [initialPhotoPath] is
  /// used when this is empty.
  final List<String> initialPhotoPaths;

  /// Existing custom colour ("#RRGGBB") when editing.
  final String? initialColorHex;

  /// Fires whenever the chosen colour changes (used to update the map pin).
  final ValueChanged<Color>? onColorChanged;

  /// Camera / library picker (injectable for tests).
  final WaypointPhotoPicker pickPhoto;

  /// Trips for the "Add to trip" chips (hidden when empty) and the ones
  /// selected initially.
  final List<WaypointTripOption> trips;
  final Set<String> initialTripIds;

  /// Available folders for organising waypoints, plus the initial selection.
  final List<WaypointFolder> folders;
  final String? initialFolderId;

  /// Callback to create a new folder inline from the editor.
  final Future<WaypointFolder?> Function(String name)? onCreateFolder;

  /// Initial tags on this waypoint and suggested existing tags.
  final List<String> initialTags;
  final List<String> suggestedTags;
  /// Existing good wind directions (for stand/blind waypoints).
  final List<String> initialGoodWinds;

  /// Current wind direction (degrees, wind FROM), or null when unknown.
  final double? currentWindDirectionDeg;

  /// Name of the walk-in route currently linked to this stand, if any.
  final String? initialWalkInRouteName;

  /// Name of the parking spot currently linked to this stand, if any.
  final String? initialParkingName;

  const WaypointEditorSheet({
    super.key,
    required this.initialName,
    required this.initialTypeId,
    required this.recentTypeIds,
    this.title = 'Add Waypoint',
    this.saveLabel = 'Save',
    this.onTypeChanged,
    this.onDirections,
    this.latitude,
    this.longitude,
    this.userLatitude,
    this.userLongitude,
    this.elevationLookup,
    this.initialNote,
    this.initialPhotoPath,
    this.initialPhotoPaths = const [],
    this.initialColorHex,
    this.onColorChanged,
    this.pickPhoto = _defaultPickPhoto,
    this.trips = const [],
    this.initialTripIds = const {},
    this.folders = const [],
    this.initialFolderId,
    this.onCreateFolder,
    this.initialTags = const [],
    this.suggestedTags = const [],
    this.initialGoodWinds = const [],
    this.currentWindDirectionDeg,
    this.initialWalkInRouteName,
    this.initialParkingName,
  });

  static const double topBarHeight = 56;
  static const double _collapsedContent = 600;

  /// Height of the collapsed sheet, so callers can pad the map camera.
  static double collapsedHeight(BuildContext context) =>
      _collapsedContent + MediaQuery.of(context).padding.bottom;

  /// Height of the top bar including the status bar inset.
  static double topInset(BuildContext context) =>
      topBarHeight + MediaQuery.of(context).padding.top;

  /// Shows the editor above the map; resolves to null when cancelled.
  static Future<WaypointEditResult?> show(
    BuildContext context, {
    required String initialName,
    required String initialTypeId,
    required List<String> recentTypeIds,
    String title = 'Add Waypoint',
    ValueChanged<WaypointType>? onTypeChanged,
    VoidCallback? onDirections,
    double? latitude,
    double? longitude,
    double? userLatitude,
    double? userLongitude,
    ElevationLookup? elevationLookup,
    String? initialNote,
    String? initialPhotoPath,
    List<String> initialPhotoPaths = const [],
    String? initialColorHex,
    ValueChanged<Color>? onColorChanged,
    WaypointPhotoPicker? pickPhoto,
    List<WaypointTripOption> trips = const [],
    Set<String> initialTripIds = const {},
    List<WaypointFolder> folders = const [],
    String? initialFolderId,
    Future<WaypointFolder?> Function(String name)? onCreateFolder,
    List<String> initialTags = const [],
    List<String> suggestedTags = const [],
    List<String> initialGoodWinds = const [],
    double? currentWindDirectionDeg,
    String? initialWalkInRouteName,
    String? initialParkingName,
  }) {
    return showGeneralDialog<WaypointEditResult>(
      context: context,
      barrierDismissible: false,
      barrierLabel: title,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 220),
      transitionBuilder: (_, anim, _, child) =>
          FadeTransition(opacity: anim, child: child),
      pageBuilder: (_, _, _) => WaypointEditorSheet(
        title: title,
        initialName: initialName,
        initialTypeId: initialTypeId,
        recentTypeIds: recentTypeIds,
        onTypeChanged: onTypeChanged,
        onDirections: onDirections,
        latitude: latitude,
        longitude: longitude,
        userLatitude: userLatitude,
        userLongitude: userLongitude,
        elevationLookup: elevationLookup,
        initialNote: initialNote,
        initialPhotoPath: initialPhotoPath,
        initialPhotoPaths: initialPhotoPaths,
        initialColorHex: initialColorHex,
        onColorChanged: onColorChanged,
        pickPhoto: pickPhoto ?? _defaultPickPhoto,
        trips: trips,
        initialTripIds: initialTripIds,
        folders: folders,
        initialFolderId: initialFolderId,
        onCreateFolder: onCreateFolder,
        initialTags: initialTags,
        suggestedTags: suggestedTags,
        initialGoodWinds: initialGoodWinds,
        currentWindDirectionDeg: currentWindDirectionDeg,
        initialWalkInRouteName: initialWalkInRouteName,
        initialParkingName: initialParkingName,
      ),
    );
  }

  @override
  State<WaypointEditorSheet> createState() => _WaypointEditorSheetState();
}

class _WaypointEditorSheetState extends State<WaypointEditorSheet> {
  static const _sheetColor = Color(0xFF1C1C1E);
  static const _barColor = Color(0xFF0E0E10);

  late final TextEditingController _name = TextEditingController(
    text: widget.initialName,
  );
  final TextEditingController _search = TextEditingController();
  late final TextEditingController _note = TextEditingController(
    text: widget.initialNote ?? '',
  );

  /// Photos the waypoint opened with.
  late final List<String> _initialPhotos = widget.initialPhotoPaths.isNotEmpty
      ? [...widget.initialPhotoPaths]
      : [?widget.initialPhotoPath];

  /// Photos shown in the sheet: kept existing ones and newly picked ones.
  late final List<String> _photos = [..._initialPhotos];
  late Color _color = WaypointColors.resolve(widget.initialColorHex);
  late bool _customColor =
      WaypointColors.tryParse(widget.initialColorHex) != null;
  final FocusNode _nameFocus = FocusNode();
  late String _typeId = widget.initialTypeId;
  bool _expanded = false;
  String _query = '';

  /// Terrain elevation (metres) at the waypoint, once looked up.
  double? _elevationMeters;

  @override
  void initState() {
    super.initState();
    if (widget.latitude != null && widget.longitude != null) {
      _loadElevation(widget.latitude!, widget.longitude!);
    }
  }

  /// Looks up the terrain elevation without blocking the sheet from opening;
  /// the line simply gains " · 142 m" (or ft) when the answer arrives, and
  /// stays as it was when the lookup fails (offline).
  Future<void> _loadElevation(double lat, double lon) async {
    final lookup =
        widget.elevationLookup ?? ElevationService().getElevationMetersOrNull;
    double? meters;
    try {
      meters = await lookup(lat, lon);
    } catch (_) {
      meters = null;
    }
    if (!mounted || meters == null || !meters.isFinite) return;
    setState(() => _elevationMeters = meters);
  }

  late final Set<String> _tripIds = {...widget.initialTripIds};
  late final List<WaypointFolder> _folders = [...widget.folders];
  late String? _folderId = widget.initialFolderId;
  late final List<String> _tags = [...widget.initialTags];
  final TextEditingController _tagInput = TextEditingController();
  late final List<String> _goodWinds = StandWindService.normalizeGoodWinds(widget.initialGoodWinds);

  @override
  void dispose() {
    _tagInput.dispose();
    _name.dispose();
    _search.dispose();
    _note.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _select(WaypointType t) {
    if (t.id == _typeId) return;
    setState(() => _typeId = t.id);
    widget.onTypeChanged?.call(t);
  }

  void _setExpanded(bool v) {
    FocusScope.of(context).unfocus();
    setState(() {
      _expanded = v;
      if (!v) {
        _search.clear();
        _query = '';
      }
    });
  }

  bool get _hasPosition => widget.latitude != null && widget.longitude != null;

  /// Starts in-app directions (or falls back to external maps when no
  /// in-app handler is provided); nothing is saved.
  Future<void> _directions() async {
    if (!_hasPosition) return;
    FocusScope.of(context).unfocus();
    if (widget.onDirections != null) {
      Navigator.of(context).pop();
      widget.onDirections!();
      return;
    }
    await MapsDirections.navigateTo(
      context,
      widget.latitude!,
      widget.longitude!,
    );
  }

  /// "214 yd · 214° SW" from the user to this point, else the coordinates.
  String? get _distanceLine {
    if (!_hasPosition) return null;
    final lat = widget.latitude!, lng = widget.longitude!;
    final uLat = widget.userLatitude, uLng = widget.userLongitude;
    final coords = PinDirectionsMath.formatCoordinates(lat, lng);
    final base = (uLat == null || uLng == null)
        ? coords
        : '${PinDirectionsMath.formatDistance(PinDirectionsMath.distanceYards(uLat, uLng, lat, lng), context.units)} · '
              '${PinDirectionsMath.formatBearing(PinDirectionsMath.bearingDegrees(uLat, uLng, lat, lng))} · $coords';
    final elev = _elevationMeters;
    if (elev == null) return base;
    return '$base · ${context.units.elevation(elev)}';
  }

  void _save([WaypointEditorAction action = WaypointEditorAction.save]) {
    final text = _name.text.trim();
    final note = _note.text.trim();
    final newPhotos = [
      for (final p in _photos)
        if (!_initialPhotos.contains(p)) p,
    ];
    Navigator.of(context).pop(
      WaypointEditResult(
        name: text.isEmpty ? WaypointTypes.defaultName(DateTime.now()) : text,
        typeId: _typeId,
        note: note.isEmpty ? null : note,
        newPhotoPath: newPhotos.isEmpty ? null : newPhotos.first,
        removePhoto: _initialPhotos.isNotEmpty && _photos.isEmpty,
        tripIds: widget.trips.isEmpty ? null : {..._tripIds},
        keptPhotoPaths: [
          for (final p in _photos)
            if (_initialPhotos.contains(p)) p,
        ],
        newPhotoPaths: newPhotos,
        colorHex: _customColor ? WaypointColors.toHex(_color) : null,
        folderId: _folderId,
        tags: _tags,
        goodWinds: StandWindService.isStandType(_typeId) ? _goodWinds : const [],
        action: action,
      ),
    );
  }

  void _addTagFromInput() {
    final raw = _tagInput.text.trim();
    if (raw.isEmpty) return;
    final parts = raw.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty);
    setState(() {
      for (final p in parts) {
        if (!_tags.any((t) => t.toLowerCase() == p.toLowerCase())) {
          _tags.add(p);
        }
      }
      _tagInput.clear();
    });
  }

  Future<void> _promptNewFolder() async {
    final onCreate = widget.onCreateFolder;
    if (onCreate == null) return;
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.grey[850],
        title: const Text('New Folder', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Property or hunting area name',
            hintStyle: TextStyle(color: Colors.white38),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    // Dispose after the dialog's exit animation; disposing now makes the
    // closing dialog rebuild with a disposed controller.
    Future<void>.delayed(const Duration(seconds: 1), ctrl.dispose);
    if (name == null || name.isEmpty) return;
    final created = await onCreate(name);
    if (created != null && mounted) {
      setState(() {
        if (!_folders.any((f) => f.id == created.id)) {
          _folders.add(created);
        }
        _folderId = created.id;
      });
    }
  }

  Widget _folderAndTagsSection() {
    final suggestions = [
      for (final s in widget.suggestedTags)
        if (!_tags.any((t) => t.toLowerCase() == s.toLowerCase())) s,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Folder', style: _sectionTitle),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            ChoiceChip(
              key: const ValueKey('waypoint-folder-unfiled'),
              label: const Text('Unfiled'),
              selected: _folderId == null,
              selectedColor: kWaypointAccent.withAlpha(120),
              onSelected: (_) => setState(() => _folderId = null),
            ),
            for (final f in _folders)
              ChoiceChip(
                key: ValueKey('waypoint-folder-${f.id}'),
                avatar: Icon(Icons.folder, size: 16, color: f.color),
                label: Text(f.name),
                selected: _folderId == f.id,
                selectedColor: f.color.withAlpha(120),
                onSelected: (_) => setState(() => _folderId = f.id),
              ),
            if (widget.onCreateFolder != null)
              ActionChip(
                key: const ValueKey('waypoint-folder-new'),
                avatar: const Icon(Icons.create_new_folder_outlined, size: 16),
                label: const Text('New'),
                onPressed: _promptNewFolder,
              ),
          ],
        ),
        const SizedBox(height: 16),
        const Text('Tags', style: _sectionTitle),
        const SizedBox(height: 8),
        if (_tags.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final t in _tags)
                  InputChip(
                    key: ValueKey('waypoint-tag-chip-$t'),
                    label: Text('#$t'),
                    onDeleted: () => setState(() => _tags.remove(t)),
                  ),
              ],
            ),
          ),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('waypoint-tag-input'),
                controller: _tagInput,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Add tag (e.g. rut, north-wind)',
                  hintStyle: const TextStyle(color: Colors.white38),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.grey[850],
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _addTagFromInput(),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              key: const ValueKey('waypoint-tag-add'),
              tooltip: 'Add tag',
              icon: const Icon(Icons.add_circle_outline, color: Colors.white70),
              onPressed: _addTagFromInput,
            ),
          ],
        ),
        if (suggestions.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final s in suggestions.take(8))
                ActionChip(
                  label: Text('+$s', style: const TextStyle(fontSize: 12)),
                  onPressed: () => setState(() => _tags.add(s)),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _tripSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Add to trip', style: _sectionTitle),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final t in widget.trips)
              FilterChip(
                key: ValueKey('waypoint-trip-${t.id}'),
                label: Text(t.name),
                selected: _tripIds.contains(t.id),
                selectedColor: kWaypointAccent.withAlpha(120),
                onSelected: (v) => setState(() {
                  if (v) {
                    _tripIds.add(t.id);
                  } else {
                    _tripIds.remove(t.id);
                  }
                }),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _pick(ImageSource source) async {
    FocusScope.of(context).unfocus();
    final path = await widget.pickPhoto(source);
    if (path == null || !mounted) return;
    setState(() => _photos.add(path));
  }

  void _selectColor(Color c) {
    setState(() {
      _color = c;
      _customColor = c != WaypointColors.defaultColor;
    });
    widget.onColorChanged?.call(c);
  }

  /// Minimal Camera / Library chooser for adding another photo.
  Future<void> _addAnotherPhoto() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: const Color(0xFF2C2C2E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Camera'),
              onTap: () => Navigator.pop(c, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Library'),
              onTap: () => Navigator.pop(c, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source != null) await _pick(source);
  }

  void _removePhotoAt(int index) {
    setState(() => _photos.removeAt(index));
  }

  void _viewPhotos(int index) {
    WaypointPhotoGallery.open(context, _photos, initialIndex: index);
  }

  /// Recently used types; a selected type that is not in the list is shown
  /// first so the user can always see what is selected.
  List<WaypointType> get _recentRow {
    final ids = [...widget.recentTypeIds];
    if (!ids.contains(_typeId)) {
      ids.insert(0, _typeId);
      ids.removeLast();
    }
    return [for (final id in ids) WaypointTypes.byId(id)];
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    final topInset = WaypointEditorSheet.topInset(context);
    final available = media.size.height - topInset - keyboard;
    final collapsed = WaypointEditorSheet.collapsedHeight(context);
    final sheetHeight = _expanded
        ? media.size.height - topInset
        : collapsed.clamp(0.0, available);

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _topBar(media.padding.top),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: _expanded ? 0 : keyboard,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              height: sheetHeight,
              decoration: const BoxDecoration(
                color: _sheetColor,
                borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
                boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 16)],
              ),
              child: _sheetBody(media.padding.bottom),
            ),
          ),
        ],
      ),
    );
  }

  Widget _topBar(double statusInset) {
    return Container(
      color: _barColor,
      padding: EdgeInsets.only(top: statusInset),
      height: WaypointEditorSheet.topBarHeight + statusInset,
      child: Row(
        children: [
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              textStyle: const TextStyle(fontSize: 16),
            ),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          Expanded(
            child: Text(
              widget.title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: kWaypointAccent,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              textStyle: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            onPressed: _save,
            child: Text(widget.saveLabel),
          ),
        ],
      ),
    );
  }

  Widget _sheetBody(double bottomInset) {
    final results = WaypointTypes.search(_query);
    return Column(
      children: [
        const SizedBox(height: 8),
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: Colors.white24,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Expanded(
          child: CustomScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                sliver: SliverToBoxAdapter(child: _nameField()),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
                sliver: SliverToBoxAdapter(child: _typeHeader()),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                sliver: SliverToBoxAdapter(child: _recentRowWidget()),
              ),
              if (_expanded) ..._expandedSlivers(results),
              if (StandWindService.isStandType(_typeId))
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                  sliver: SliverToBoxAdapter(
                    child: _huntingSpotSection(),
                  ),
                ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                sliver: SliverToBoxAdapter(child: _colorSection()),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                sliver: SliverToBoxAdapter(child: _photoSection()),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                sliver: SliverToBoxAdapter(child: _noteField()),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                sliver: SliverToBoxAdapter(child: _folderAndTagsSection()),
              ),
              if (widget.trips.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  sliver: SliverToBoxAdapter(child: _tripSection()),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 12 + bottomInset),
          child: Row(
            children: [
              if (_hasPosition) ...[
                Expanded(
                  flex: 5,
                  child: SizedBox(
                    height: 52,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white30),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: _directions,
                      icon: const Icon(Icons.directions, size: 22),
                      label: const Text('Directions'),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                flex: 4,
                child: SizedBox(
                  height: 52,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kWaypointAccent,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    onPressed: _save,
                    child: Text(widget.saveLabel),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _nameField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Waypoint Name',
          style: TextStyle(color: Colors.white60, fontSize: 12),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _name,
          focusNode: _nameFocus,
          textInputAction: TextInputAction.done,
          cursorColor: kWaypointAccent,
          style: const TextStyle(color: Colors.white, fontSize: 18),
          onTap: () {
            // Select the default name so typing replaces it.
            if (_name.text == widget.initialName) {
              _name.selection = TextSelection(
                baseOffset: 0,
                extentOffset: _name.text.length,
              );
            }
          },
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 14,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Colors.white24),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: kWaypointAccent, width: 1.5),
            ),
          ),
        ),
        if (_distanceLine != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.near_me, size: 14, color: Colors.white54),
              const SizedBox(width: 6),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _distanceLine!,
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  static const _sectionTitle = TextStyle(
    color: Colors.white70,
    fontSize: 15,
    fontWeight: FontWeight.w600,
  );

  /// Photos: a prominent Camera / Library card when empty, otherwise a
  /// strip of thumbnails (tap to view, x to remove) with an Add tile.
  Widget _photoSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _photos.isEmpty ? 'Add a Photo' : 'Photos (${_photos.length})',
          style: _sectionTitle,
        ),
        const SizedBox(height: 10),
        if (_photos.isEmpty)
          Row(
            key: const ValueKey('waypoint-photo-empty'),
            children: [
              Expanded(
                child: _photoButton(
                  icon: Icons.photo_camera_outlined,
                  label: 'Camera',
                  onTap: () => _pick(ImageSource.camera),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _photoButton(
                  icon: Icons.photo_library_outlined,
                  label: 'Library',
                  onTap: () => _pick(ImageSource.gallery),
                ),
              ),
            ],
          )
        else
          SizedBox(
            key: const ValueKey('waypoint-photo-strip'),
            height: 96,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _photos.length + 1,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                if (i == _photos.length) {
                  return InkWell(
                    key: const ValueKey('waypoint-photo-add'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: _addAnotherPhoto,
                    child: Container(
                      width: 96,
                      decoration: BoxDecoration(
                        color: const Color(0xFF2C2C2E),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.add_a_photo_outlined,
                            color: kWaypointAccent,
                          ),
                          SizedBox(height: 4),
                          Text('Add', style: TextStyle(color: Colors.white70)),
                        ],
                      ),
                    ),
                  );
                }
                return _thumb(i);
              },
            ),
          ),
      ],
    );
  }

  Widget _thumb(int i) {
    return SizedBox(
      key: ValueKey('waypoint-photo-$i'),
      width: 96,
      height: 96,
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: () => _viewPhotos(i),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.file(
                File(_photos[i]),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const MissingPhotoPlaceholder(),
              ),
            ),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: GestureDetector(
              key: ValueKey('waypoint-photo-remove-$i'),
              onTap: () => _removePhotoAt(i),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: const BoxDecoration(
                  color: Colors.black87,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.close, size: 16, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Horizontal row of colour swatches; the selected one shows a check in
  /// a contrasting colour.
  Widget _huntingSpotSection() {
    final windsText = _goodWinds.isEmpty ? 'Not set' : _goodWinds.join(', ');
    final walkInText =
        widget.initialWalkInRouteName?.trim().isNotEmpty == true
        ? widget.initialWalkInRouteName!
        : 'Not set';
    final parkingText =
        widget.initialParkingName?.trim().isNotEmpty == true
        ? widget.initialParkingName!
        : 'Not set';
    return Container(
      key: const ValueKey('editor-hunting-spot-section'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.forest_outlined, color: Colors.orangeAccent, size: 17),
              SizedBox(width: 6),
              Text(
                'Hunting Spot',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _spotActionRow(
            buttonKey: const ValueKey('editor-set-good-winds-map'),
            summaryKey: const ValueKey('editor-good-winds-summary'),
            icon: Icons.air,
            title: 'Good Winds',
            subtitle: windsText,
            buttonLabel: _goodWinds.isEmpty ? 'Set on map' : 'Edit on map',
            onPressed: () => _save(WaypointEditorAction.pickGoodWindsOnMap),
          ),
          const Divider(color: Colors.white12, height: 18),
          _spotActionRow(
            buttonKey: const ValueKey('editor-set-walk-in'),
            summaryKey: const ValueKey('editor-walk-in-summary'),
            icon: Icons.route,
            title: 'Walk-in Route',
            subtitle: walkInText,
            buttonLabel: widget.initialWalkInRouteName == null ? 'Set' : 'Change',
            onPressed: () => _save(WaypointEditorAction.setWalkInRoute),
          ),
          const Divider(color: Colors.white12, height: 18),
          _spotActionRow(
            buttonKey: const ValueKey('editor-set-parking'),
            summaryKey: const ValueKey('editor-parking-summary'),
            icon: Icons.local_parking,
            title: 'Parking Spot',
            subtitle: parkingText,
            buttonLabel: widget.initialParkingName == null ? 'Set' : 'Change',
            onPressed: () => _save(WaypointEditorAction.setParkingSpot),
          ),
        ],
      ),
    );
  }

  Widget _spotActionRow({
    required Key buttonKey,
    required Key summaryKey,
    required IconData icon,
    required String title,
    required String subtitle,
    required String buttonLabel,
    required VoidCallback onPressed,
  }) {
    return Row(
      children: [
        Icon(icon, color: Colors.white70, size: 18),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                subtitle,
                key: summaryKey,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(
          key: buttonKey,
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.orangeAccent,
            side: const BorderSide(color: Colors.orangeAccent),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            minimumSize: const Size(0, 34),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: Text(
            buttonLabel,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }

  Widget _colorSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Color', style: _sectionTitle),
        const SizedBox(height: 10),
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: WaypointColors.palette.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, i) {
              final c = WaypointColors.palette[i];
              final selected = c.toARGB32() == _color.toARGB32();
              return GestureDetector(
                key: ValueKey('waypoint-color-${WaypointColors.toHex(c)}'),
                onTap: () => _selectColor(c),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected
                          ? Colors.white
                          : (WaypointColors.isLight(c)
                                ? Colors.black26
                                : Colors.white24),
                      width: selected ? 3 : 1,
                    ),
                  ),
                  child: selected
                      ? Icon(
                          Icons.check,
                          size: 20,
                          color: WaypointColors.glyphOn(c),
                        )
                      : null,
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _photoButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      height: 76,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF2C2C2E),
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        onPressed: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 28, color: kWaypointAccent),
            const SizedBox(height: 6),
            Text(
              label,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

  Widget _noteField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Description', style: _sectionTitle),
        const SizedBox(height: 10),
        TextField(
          key: const ValueKey('waypoint-note'),
          controller: _note,
          minLines: 2,
          maxLines: 5,
          textCapitalization: TextCapitalization.sentences,
          cursorColor: kWaypointAccent,
          style: const TextStyle(color: Colors.white, fontSize: 16),
          decoration: InputDecoration(
            hintText: "What's here? e.g. fresh rub, trail camera, stand",
            hintStyle: const TextStyle(color: Colors.white38),
            filled: true,
            fillColor: const Color(0xFF2C2C2E),
            contentPadding: const EdgeInsets.all(14),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: kWaypointAccent, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }

  Widget _typeHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [const Text('Icon', style: _sectionTitle)],
    );
  }

  Widget _recentRowWidget() {
    final row = _recentRow;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final t in row)
            Expanded(
              child: WaypointTypeCell(
                label: t.label,
                selected: t.id == _typeId,
                color: _color,
                glyph: (c) => WaypointGlyph(type: t, color: c),
                onTap: () => _select(t),
              ),
            ),
          Expanded(
            child: WaypointTypeCell(
              label: _expanded ? 'Less' : 'More',
              selected: false,
              glyph: (c) =>
                  Icon(_expanded ? Icons.close : Icons.add, color: c, size: 28),
              onTap: () => _setExpanded(!_expanded),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _expandedSlivers(List<WaypointType> results) {
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        sliver: SliverToBoxAdapter(
          child: TextField(
            controller: _search,
            onChanged: (v) => setState(() => _query = v),
            cursorColor: kWaypointAccent,
            style: const TextStyle(color: Colors.white, fontSize: 16),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search',
              hintStyle: const TextStyle(color: Colors.white38),
              prefixIcon: const Icon(Icons.search, color: Colors.white54),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.cancel, color: Colors.white38),
                      onPressed: () => setState(() {
                        _search.clear();
                        _query = '';
                      }),
                    ),
              filled: true,
              fillColor: const Color(0xFF2C2C2E),
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
      ),
      const SliverPadding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
        sliver: SliverToBoxAdapter(
          child: Text(
            'All Types',
            style: TextStyle(color: Colors.white54, fontSize: 13),
          ),
        ),
      ),
      if (results.isEmpty)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                'No matching types',
                style: TextStyle(color: Colors.white54),
              ),
            ),
          ),
        )
      else
        for (final (category, types) in WaypointTypes.grouped(_query)) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Text(
                category.label.toUpperCase(),
                key: ValueKey('waypoint-category-${category.id}'),
                style: const TextStyle(
                  color: Colors.white54,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 5,
                mainAxisExtent: 100,
              ),
              delegate: SliverChildBuilderDelegate((context, i) {
                final t = types[i];
                return WaypointTypeCell(
                  key: ValueKey('waypoint-type-${t.id}'),
                  label: t.label,
                  selected: t.id == _typeId,
                  color: _color,
                  glyph: (c) => WaypointGlyph(type: t, color: c),
                  onTap: () => _select(t),
                );
              }, childCount: types.length),
            ),
          ),
        ],
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: GestureDetector(
            onTap: _showCredits,
            child: const Text(
              'Icon credits: game-icons.net (CC BY 3.0), Phosphor, Tabler, '
              'Fluent Emoji, Material Design Icons, Temaki',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white30, fontSize: 11),
            ),
          ),
        ),
      ),
    ];
  }

  void _showCredits() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF2C2C2E),
        title: const Text(
          'Icon credits',
          style: TextStyle(color: Colors.white),
        ),
        content: Text(
          WaypointTypes.iconCredits,
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}
