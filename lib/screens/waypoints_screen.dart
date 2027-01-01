import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';

import '../models/poi.dart';
import '../models/waypoint_colors.dart';
import '../models/waypoint_folder.dart';
import '../blocs/gpx_route_cubit.dart';
import '../services/backup/share_data.dart';
import '../services/gpx/gpx_files.dart';
import '../services/gpx/kmz_export.dart';
import '../services/gpx/gpx_parser.dart';
import '../services/gpx/gpx_waypoint_importer.dart';
import '../services/poi_service.dart';
import '../services/waypoint_folder_service.dart';
import '../widgets/share_selection.dart';
import 'map/waypoint_editor_sheet.dart' show WaypointGlyph;
import 'share_items_screen.dart';

/// Every saved waypoint, organised by folder and tag, with search,
/// map filtering, bulk move/tag, and .atlix sharing.
class WaypointsScreen extends StatefulWidget {
  final PoiService? service;
  final WaypointFolderService? folderService;

  /// Shows a waypoint on the map. Without it a tap selects the waypoint.
  final ValueChanged<Poi>? onOpen;

  /// Applies the chosen folder/tag filter to the map and closes this screen.
  final ValueChanged<WaypointMapFilter>? onApplyFilter;

  /// Initial map filter currently active on the map (if any).
  final WaypointMapFilter initialFilter;

  /// Called when waypoints or folders are modified so the map can redraw.
  final VoidCallback? onChanged;

  /// Starts in selection mode with this waypoint picked.
  final String? preselect;

  const WaypointsScreen({
    super.key,
    this.service,
    this.folderService,
    this.onOpen,
    this.onApplyFilter,
    this.initialFilter = WaypointMapFilter.none,
    this.onChanged,
    this.preselect,
  });

  @override
  State<WaypointsScreen> createState() => _WaypointsScreenState();
}

class _WaypointsScreenState extends State<WaypointsScreen>
    with ShareSelectionState {
  static const _uuid = Uuid();

  @override
  String get shareDomain => 'waypoints';

  late final PoiService _service = widget.service ?? PoiService();
  late final WaypointFolderService? _folderService =
      widget.folderService ??
      (widget.service == null ? WaypointFolderService() : null);

  List<Poi>? _pois;
  List<WaypointFolder> _folders = const [];
  String _query = '';
  late String? _selectedFolderId = widget.initialFilter.folderId;
  late String? _selectedTag = widget.initialFilter.tag;

  @override
  void initState() {
    super.initState();
    if (widget.preselect != null) selection.start(widget.preselect);
    _load();
  }

  Future<void> _load() async {
    final pois = await _service.loadAll();
    List<WaypointFolder> folders = const [];
    final fs = _folderService;
    if (fs != null) {
      try {
        folders = await fs.loadAll();
      } catch (_) {
        folders = const [];
      }
    }
    pois.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    if (mounted) {
      setState(() {
        _pois = pois;
        _folders = folders;
        if (_selectedFolderId != null &&
            _selectedFolderId != kUnfiledFolderId &&
            !folders.any((f) => f.id == _selectedFolderId)) {
          _selectedFolderId = null;
        }
      });
    }
  }

  Map<String, WaypointFolder> get _folderById => {
    for (final f in _folders) f.id: f,
  };

  List<String> get _allTags {
    final seen = <String, String>{};
    for (final p in _pois ?? const <Poi>[]) {
      for (final t in p.tags) {
        seen.putIfAbsent(t.toLowerCase(), () => t);
      }
    }
    final list = seen.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  WaypointMapFilter get _currentFilter =>
      WaypointMapFilter(folderId: _selectedFolderId, tag: _selectedTag);

  List<Poi> get _visible {
    final q = _query.trim().toLowerCase();
    final all = _pois ?? const <Poi>[];
    final filter = _currentFilter;
    final folderMap = _folderById;
    return [
      for (final p in all)
        if (filter.matches(p) &&
            (q.isEmpty ||
                p.displayName.toLowerCase().contains(q) ||
                p.waypointType.label.toLowerCase().contains(q) ||
                (p.note ?? '').toLowerCase().contains(q) ||
                (p.folderId != null &&
                    (folderMap[p.folderId]?.name.toLowerCase().contains(q) ??
                        false)) ||
                p.tags.any((t) => t.toLowerCase().contains(q))))
          p,
    ];
  }

  int _countInFolder(String? folderId) {
    final all = _pois ?? const <Poi>[];
    if (folderId == null) return all.length;
    if (folderId == kUnfiledFolderId) {
      return all.where((p) => p.folderId == null).length;
    }
    return all.where((p) => p.folderId == folderId).length;
  }

  Future<WaypointFolder?> _createFolderDialog({WaypointFolder? editing}) async {
    final ctrl = TextEditingController(text: editing?.name ?? '');
    String? chosenHex = editing?.colorHex;
    final result = await showDialog<(String, String?)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          backgroundColor: Colors.grey[850],
          title: Text(
            editing == null ? 'New Folder' : 'Rename Folder',
            style: const TextStyle(color: Colors.white),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const Key('folder-name-input'),
                controller: ctrl,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  hintText: 'Property or hunting area name',
                  hintStyle: TextStyle(color: Colors.white38),
                ),
                onSubmitted: (v) =>
                    Navigator.pop(ctx, (v.trim(), chosenHex)),
              ),
              const SizedBox(height: 14),
              const Text(
                'Colour',
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in WaypointColors.palette)
                    GestureDetector(
                      onTap: () =>
                          setDialog(() => chosenHex = WaypointColors.toHex(c)),
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: WaypointColors.toHex(c) == chosenHex
                                ? Colors.white
                                : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            TextButton(
              key: const Key('folder-save-btn'),
              onPressed: () =>
                  Navigator.pop(ctx, (ctrl.text.trim(), chosenHex)),
              child: Text(editing == null ? 'Create' : 'Save'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    if (result == null || result.$1.isEmpty) return null;
    final folder = editing == null
        ? WaypointFolder(
            id: _uuid.v4(),
            name: result.$1,
            colorHex: result.$2,
            createdAt: DateTime.now(),
          )
        : editing.copyWith(name: result.$1, colorHex: result.$2);
    await _folderService?.save(folder);
    await _load();
    widget.onChanged?.call();
    return folder;
  }

  Future<void> _importGpx() async {
    final fs = _folderService ?? WaypointFolderService();
    try {
      final picked = await GpxFiles.pick();
      if (picked == null || !mounted) return;
      final bundle = GpxParser.parseBundle(
        picked.text,
        fallbackName: picked.fallbackName,
      );
      GpxRouteCubit? routeCubit;
      try {
        routeCubit = context.read<GpxRouteCubit>();
      } catch (_) {
        routeCubit = null;
      }
      final summary = await GpxWaypointImporter.importBundle(
        bundle,
        poiService: _service,
        folderService: fs,
        saveRoute: routeCubit == null
            ? null
            : (r) async {
                await routeCubit!.saveRoute(r, activate: false);
              },
      );
      await _load();
      widget.onChanged?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(summary.describe())),
        );
      }
    } on GpxFormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not import that GPX file.')),
        );
      }
    }
  }

  Future<void> _deleteFolder(WaypointFolder folder) async {
    final count = _countInFolder(folder.id);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.grey[850],
        title: const Text('Delete Folder?', style: TextStyle(color: Colors.white)),
        content: Text(
          count == 0
              ? 'Remove "${folder.name}"?'
              : 'Remove "${folder.name}"? Its $count waypoint${count == 1 ? '' : 's'} will be kept in Unfiled.',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _folderService?.delete(folder.id, poiService: _service);
    if (_selectedFolderId == folder.id) _selectedFolderId = null;
    await _load();
    widget.onChanged?.call();
  }

  Future<void> _bulkMoveSelected(List<String> selectedIds) async {
    if (selectedIds.isEmpty) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text(
                'Move ${selectedIds.length} waypoint${selectedIds.length == 1 ? '' : 's'} to folder',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            ListTile(
              key: const Key('bulk-move-unfiled'),
              leading: const Icon(Icons.folder_off_outlined, color: Colors.white70),
              title: const Text('Unfiled', style: TextStyle(color: Colors.white)),
              onTap: () => Navigator.pop(ctx, kUnfiledFolderId),
            ),
            for (final f in _folders)
              ListTile(
                key: ValueKey('bulk-move-folder-${f.id}'),
                leading: Icon(Icons.folder, color: f.color),
                title: Text(f.name, style: const TextStyle(color: Colors.white)),
                onTap: () => Navigator.pop(ctx, f.id),
              ),
            ListTile(
              key: const Key('bulk-move-new-folder'),
              leading: const Icon(Icons.create_new_folder_outlined, color: Colors.tealAccent),
              title: const Text(
                'New folder...',
                style: TextStyle(color: Colors.tealAccent),
              ),
              onTap: () => Navigator.pop(ctx, '__new__'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    String? targetFolderId;
    if (choice == '__new__') {
      final created = await _createFolderDialog();
      if (created == null) return;
      targetFolderId = created.id;
    } else if (choice == kUnfiledFolderId) {
      targetFolderId = null;
    } else {
      targetFolderId = choice;
    }
    final moved = await _service.moveToFolder(selectedIds, targetFolderId);
    selection.stop();
    await _load();
    widget.onChanged?.call();
    if (mounted) {
      final targetName = targetFolderId == null
          ? 'Unfiled'
          : (_folderById[targetFolderId]?.name ?? 'folder');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Moved $moved waypoint${moved == 1 ? '' : 's'} to $targetName',
          ),
        ),
      );
    }
  }

  Future<void> _bulkTagSelected(List<String> selectedIds) async {
    if (selectedIds.isEmpty) return;
    final ctrl = TextEditingController();
    final tag = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.grey[850],
        title: Text(
          'Add tag to ${selectedIds.length} waypoint${selectedIds.length == 1 ? '' : 's'}',
          style: const TextStyle(color: Colors.white, fontSize: 17),
        ),
        content: TextField(
          key: const Key('bulk-tag-input'),
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'e.g. rut, north-wind',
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
            key: const Key('bulk-tag-apply'),
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (tag == null || tag.isEmpty) return;
    final updated = await _service.addTag(selectedIds, tag);
    selection.stop();
    await _load();
    widget.onChanged?.call();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Tagged $updated waypoint${updated == 1 ? '' : 's'} with #$tag',
          ),
        ),
      );
    }
  }

  PreferredSizeWidget _buildSelectionAppBar(List<String> allIds) {
    final chosen = allIds.where(selection.contains).toList();
    final everything = chosen.length == allIds.length && allIds.isNotEmpty;
    return AppBar(
      backgroundColor: Colors.teal.shade900,
      foregroundColor: Colors.white,
      leading: IconButton(
        key: const Key('share-cancel'),
        tooltip: 'Cancel selection',
        icon: const Icon(Icons.close),
        onPressed: selection.stop,
      ),
      title: Text('${chosen.length} selected', key: const Key('share-count')),
      actions: [
        IconButton(
          key: const Key('share-select-all'),
          tooltip: everything ? 'Deselect all' : 'Select all',
          icon: Icon(everything ? Icons.deselect : Icons.select_all),
          onPressed: everything
              ? selection.clear
              : () => selection.selectAll(allIds),
        ),
        IconButton(
          key: const Key('waypoints-bulk-move'),
          tooltip: 'Move to folder',
          icon: const Icon(Icons.drive_file_move_outlined),
          onPressed: chosen.isEmpty ? null : () => _bulkMoveSelected(chosen),
        ),
        IconButton(
          key: const Key('waypoints-bulk-tag'),
          tooltip: 'Add tag',
          icon: const Icon(Icons.label_outline),
          onPressed: chosen.isEmpty ? null : () => _bulkTagSelected(chosen),
        ),
        IconButton(
          key: const Key('share-selected'),
          tooltip: 'Share',
          icon: const Icon(Icons.ios_share),
          onPressed: chosen.isEmpty
              ? null
              : () => selection.share(context, allIds),
        ),
      ],
    );
  }

  Future<void> _exportKmz(BuildContext anchor) async {
    try {
      final bytes = await KmzExport.buildAll();
      if (!anchor.mounted) return;
      await KmzExport.share(anchor, 'Atlix export', bytes);
    } catch (_) {
      if (!anchor.mounted) return;
      ScaffoldMessenger.of(anchor).showSnackBar(
        const SnackBar(content: Text('Could not export KMZ.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final pois = _pois;
    final visible = _visible;
    final shown = {for (final p in visible) p.id};
    final allSelectable = [
      for (final p in pois ?? const <Poi>[])
        if (selection.contains(p.id) || shown.contains(p.id)) p.id,
    ];
    final folderMap = _folderById;
    final selectedFolder =
        (_selectedFolderId != null && _selectedFolderId != kUnfiledFolderId)
        ? folderMap[_selectedFolderId]
        : null;
    final tags = _allTags;

    return Scaffold(
      backgroundColor: Colors.grey[900],
      appBar: selection.active
          ? _buildSelectionAppBar(allSelectable)
          : AppBar(
              title: const Text('Waypoints'),
              backgroundColor: Colors.grey[850],
              foregroundColor: Colors.white,
              actions: [
                IconButton(
                  key: const Key('waypoints-export-kmz'),
                  tooltip: 'Export KMZ for Google Earth',
                  icon: const Icon(Icons.public),
                  onPressed: () => _exportKmz(context),
                ),
                IconButton(
                  key: const Key('waypoints-import-gpx'),
                  tooltip: 'Import GPX (onX / HuntStand)',
                  icon: const Icon(Icons.file_open_outlined),
                  onPressed: _importGpx,
                ),
                IconButton(
                  key: const Key('waypoints-new-folder'),
                  tooltip: 'New folder',
                  icon: const Icon(Icons.create_new_folder_outlined),
                  onPressed: () => _createFolderDialog(),
                ),
                if (pois != null && pois.isNotEmpty)
                  ShareSelectButton(selection),
              ],
            ),
      body: pois == null
          ? const Center(child: CircularProgressIndicator())
          : pois.isEmpty
          ? const Center(
              child: Text(
                'No waypoints yet',
                style: TextStyle(color: Colors.white54, fontSize: 16),
              ),
            )
          : Column(
              children: [
                // Folder filter bar
                SizedBox(
                  height: 46,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          key: const Key('folder-chip-all'),
                          label: Text('All (${pois.length})'),
                          selected: _selectedFolderId == null,
                          onSelected: (_) =>
                              setState(() => _selectedFolderId = null),
                        ),
                      ),
                      for (final f in _folders)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            key: ValueKey('folder-chip-${f.id}'),
                            avatar: Icon(Icons.folder, size: 16, color: f.color),
                            label: Text('${f.name} (${_countInFolder(f.id)})'),
                            selected: _selectedFolderId == f.id,
                            onSelected: (_) =>
                                setState(() => _selectedFolderId = f.id),
                          ),
                        ),
                      if (_folders.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            key: const Key('folder-chip-unfiled'),
                            label: Text(
                              'Unfiled (${_countInFolder(kUnfiledFolderId)})',
                            ),
                            selected: _selectedFolderId == kUnfiledFolderId,
                            onSelected: (_) => setState(
                              () => _selectedFolderId = kUnfiledFolderId,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),

                // Tag filter bar (when tags exist)
                if (tags.isNotEmpty)
                  SizedBox(
                    height: 38,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      children: [
                        for (final t in tags)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: FilterChip(
                              key: ValueKey('tag-filter-$t'),
                              label: Text('#$t', style: const TextStyle(fontSize: 12)),
                              selected: _selectedTag?.toLowerCase() == t.toLowerCase(),
                              onSelected: (on) => setState(
                                () => _selectedTag = on ? t : null,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                      ],
                    ),
                  ),

                // Folder / Map filter action bar
                if (!selection.active &&
                    (_currentFilter.isActive || widget.initialFilter.isActive))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
                    child: Row(
                      children: [
                        if (widget.onApplyFilter != null)
                          TextButton.icon(
                            key: const Key('waypoints-show-on-map'),
                            icon: const Icon(Icons.map_outlined, size: 18),
                            label: Text(
                              _currentFilter.isActive
                                  ? 'Filter map (${visible.length})'
                                  : 'Show all on map',
                            ),
                            onPressed: () {
                              widget.onApplyFilter!(_currentFilter);
                              Navigator.of(context).pop();
                            },
                          ),
                        const Spacer(),
                        if (selectedFolder != null) ...[
                          IconButton(
                            key: const Key('folder-share-btn'),
                            tooltip: 'Share folder (.atlix)',
                            icon: const Icon(
                              Icons.ios_share,
                              size: 20,
                              color: Colors.white70,
                            ),
                            onPressed: () => openShareItems(
                              context,
                              ShareSelection.of('waypoint_folders', [
                                selectedFolder.id,
                              ]),
                            ),
                          ),
                          IconButton(
                            key: const Key('folder-rename-btn'),
                            tooltip: 'Rename folder',
                            icon: const Icon(
                              Icons.edit_outlined,
                              size: 20,
                              color: Colors.white70,
                            ),
                            onPressed: () =>
                                _createFolderDialog(editing: selectedFolder),
                          ),
                          IconButton(
                            key: const Key('folder-delete-btn'),
                            tooltip: 'Delete folder',
                            icon: const Icon(
                              Icons.delete_outline,
                              size: 20,
                              color: Colors.redAccent,
                            ),
                            onPressed: () => _deleteFolder(selectedFolder),
                          ),
                        ],
                      ],
                    ),
                  ),

                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                  child: TextField(
                    key: const Key('waypoints-search'),
                    onChanged: (v) => setState(() => _query = v),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Search waypoints, folders, or tags',
                      isDense: true,
                    ),
                  ),
                ),
                if (!selection.active)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Long-press a waypoint to move, tag, or share several at once.',
                        style: TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                    ),
                  ),
                Expanded(
                  child: visible.isEmpty
                      ? const Center(
                          child: Text(
                            'No matching waypoints',
                            style: TextStyle(
                              color: Colors.white54,
                              fontSize: 15,
                            ),
                          ),
                        )
                      : ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (context, i) {
                            final p = visible[i];
                            final folder = p.folderId != null
                                ? folderMap[p.folderId]
                                : null;
                            final metaParts = <String>[
                              p.waypointType.label,
                              if (folder != null) folder.name,
                              '${p.latitude.toStringAsFixed(4)}, ${p.longitude.toStringAsFixed(4)}',
                              if (p.photoPaths.isNotEmpty)
                                '${p.photoPaths.length} photo${p.photoPaths.length == 1 ? '' : 's'}',
                              for (final t in p.tags) '#$t',
                            ];
                            return ShareSelectable(
                              controller: selection,
                              id: p.id,
                              child: ListTile(
                                key: ValueKey('waypoint-row-${p.id}'),
                                leading: CircleAvatar(
                                  backgroundColor: p.color,
                                  child: WaypointGlyph(
                                    type: p.waypointType,
                                    size: 22,
                                    color: WaypointColors.glyphOn(p.color),
                                  ),
                                ),
                                title: Text(
                                  p.displayName,
                                  style: const TextStyle(color: Colors.white),
                                ),
                                subtitle: Text(
                                  metaParts.join(' • '),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 12,
                                  ),
                                ),
                                trailing: selection.active
                                    ? null
                                    : IconButton(
                                        key: ValueKey('waypoint-share-${p.id}'),
                                        tooltip: 'Share with a friend',
                                        icon: const Icon(
                                          Icons.share_outlined,
                                          color: Colors.white54,
                                        ),
                                        onPressed: () => openShareItems(
                                          context,
                                          ShareSelection.of('waypoints', [p.id]),
                                        ),
                                      ),
                                onTap: () {
                                  final open = widget.onOpen;
                                  if (open == null) {
                                    selection.start(p.id);
                                  } else {
                                    Navigator.of(context).pop();
                                    open(p);
                                  }
                                },
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}
