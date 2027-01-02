import 'package:flutter/material.dart';

import '../../models/poi.dart';
import '../../models/stand_group.dart';
import '../../services/stand_group_service.dart';
import '../../services/stand_wind_service.dart';

/// Bottom sheet to create, rename, delete, edit membership of, and activate
/// [StandGroup] collections on the map.
class StandGroupsSheet extends StatefulWidget {
  final List<Poi> allPois;
  final StandGroupService service;
  final String? activeGroupId;
  final ValueChanged<StandGroup> onShowGroup;
  final VoidCallback? onClearActiveGroup;

  const StandGroupsSheet({
    super.key,
    required this.allPois,
    required this.service,
    required this.onShowGroup,
    this.activeGroupId,
    this.onClearActiveGroup,
  });

  static Future<void> show(
    BuildContext context, {
    required List<Poi> allPois,
    required StandGroupService service,
    required ValueChanged<StandGroup> onShowGroup,
    String? activeGroupId,
    VoidCallback? onClearActiveGroup,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.85,
        ),
        child: StandGroupsSheet(
          allPois: allPois,
          service: service,
          activeGroupId: activeGroupId,
          onShowGroup: (g) {
            Navigator.of(ctx).pop();
            onShowGroup(g);
          },
          onClearActiveGroup: onClearActiveGroup == null
              ? null
              : () {
                  Navigator.of(ctx).pop();
                  onClearActiveGroup();
                },
        ),
      ),
    );
  }

  @override
  State<StandGroupsSheet> createState() => _StandGroupsSheetState();
}

class _StandGroupsSheetState extends State<StandGroupsSheet> {
  List<StandGroup> _groups = const [];
  bool _loading = true;

  List<Poi> get _stands =>
      widget.allPois.where(StandWindService.isStand).toList();

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final groups = await widget.service.loadAll();
    if (!mounted) return;
    setState(() {
      _groups = groups;
      _loading = false;
    });
  }

  Future<void> _createGroup() async {
    final nameCtrl = TextEditingController();
    final selected = <String>{};
    final stands = _stands;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          key: const ValueKey('stand-group-create-dialog'),
          title: const Text('New stand group'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    key: const ValueKey('stand-group-name-field'),
                    controller: nameCtrl,
                    autofocus: true,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Group name',
                      hintText: 'e.g. North Ridge Area',
                    ),
                  ),
                  if (stands.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'Include stands',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    for (final s in stands)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(s.displayName),
                        value: selected.contains(s.id),
                        onChanged: (v) => setLocal(() {
                          if (v == true) {
                            selected.add(s.id);
                          } else {
                            selected.remove(s.id);
                          }
                        }),
                      ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('stand-group-create-confirm'),
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || nameCtrl.text.trim().isEmpty) return;
    await widget.service.create(
      nameCtrl.text.trim(),
      standPoiIds: selected.toList(),
    );
    await _reload();
  }

  Future<void> _editStands(StandGroup group) async {
    final stands = _stands;
    final selected = group.standPoiIds.toSet();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('Stands in ${group.name}'),
          content: SizedBox(
            width: double.maxFinite,
            child: stands.isEmpty
                ? const Text('No stands saved yet.')
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final s in stands)
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(s.displayName),
                            value: selected.contains(s.id),
                            onChanged: (v) => setLocal(() {
                              if (v == true) {
                                selected.add(s.id);
                              } else {
                                selected.remove(s.id);
                              }
                            }),
                          ),
                      ],
                    ),
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await widget.service.save(
      group.copyWith(
        standPoiIds: selected.toList(),
        updatedAt: DateTime.now().toUtc(),
      ),
    );
    await _reload();
  }

  Future<void> _renameGroup(StandGroup group) async {
    final ctrl = TextEditingController(text: group.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename stand group'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Group name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (ctrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok != true || ctrl.text.trim().isEmpty) return;
    await widget.service.rename(group.id, ctrl.text.trim());
    await _reload();
  }

  Future<void> _deleteGroup(StandGroup group) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete stand group?'),
        content: Text(
          'Delete "${group.name}"? Your stands and waypoints will not be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.service.delete(group.id);
    if (widget.activeGroupId == group.id) {
      widget.onClearActiveGroup?.call();
      return;
    }
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final standById = {for (final s in _stands) s.id: s};
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(
                  Icons.workspaces_outline,
                  color: Colors.orangeAccent,
                  size: 22,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Stand Groups',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                FilledButton.icon(
                  key: const ValueKey('stand-group-create'),
                  onPressed: _createGroup,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('New group'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_groups.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'Group stands in the same hunting area to show all of them and their assets on the map at once.',
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _groups.length,
                  separatorBuilder: (_, _) =>
                      const Divider(color: Colors.white12, height: 1),
                  itemBuilder: (context, i) {
                    final g = _groups[i];
                    final validStands = [
                      for (final id in g.standPoiIds)
                        if (standById.containsKey(id)) standById[id]!,
                    ];
                    final isActive = widget.activeGroupId == g.id;
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      title: Text(
                        g.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        validStands.isEmpty
                            ? 'No stands yet'
                            : '${validStands.length} stand${validStands.length == 1 ? '' : 's'}: ${validStands.map((s) => s.displayName).join(', ')}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FilledButton.tonal(
                            key: ValueKey('stand-group-show-${g.id}'),
                            onPressed: validStands.isEmpty
                                ? null
                                : () => widget.onShowGroup(g),
                            child: Text(isActive ? 'Showing' : 'Show'),
                          ),
                          PopupMenuButton<String>(
                            iconColor: Colors.white70,
                            onSelected: (action) {
                              if (action == 'stands') _editStands(g);
                              if (action == 'rename') _renameGroup(g);
                              if (action == 'delete') _deleteGroup(g);
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'stands',
                                child: Text('Edit stands'),
                              ),
                              PopupMenuItem(
                                value: 'rename',
                                child: Text('Rename'),
                              ),
                              PopupMenuItem(
                                value: 'delete',
                                child: Text('Delete'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Dialog opened from a single stand card to assign/unassign [stand] to one
/// or more groups (or create a new group right away).
Future<bool> showStandGroupPickerDialog(
  BuildContext context, {
  required Poi stand,
  required StandGroupService service,
}) async {
  var groups = await service.loadAll();
  final selected = {
    for (final g in groups)
      if (g.standPoiIds.contains(stand.id)) g.id,
  };
  if (!context.mounted) return false;
  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        key: const ValueKey('stand-group-picker-dialog'),
        title: Text('Groups for ${stand.displayName}'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (groups.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text('No stand groups yet. Create one below.'),
                  ),
                for (final g in groups)
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(g.name),
                    subtitle: Text(
                      '${g.standPoiIds.length} stand${g.standPoiIds.length == 1 ? '' : 's'}',
                    ),
                    value: selected.contains(g.id),
                    onChanged: (v) => setLocal(() {
                      if (v == true) {
                        selected.add(g.id);
                      } else {
                        selected.remove(g.id);
                      }
                    }),
                  ),
                TextButton.icon(
                  key: const ValueKey('stand-group-picker-new'),
                  onPressed: () async {
                    final ctrl = TextEditingController();
                    final createdName = await showDialog<String>(
                      context: ctx,
                      builder: (dCtx) => AlertDialog(
                        title: const Text('New stand group'),
                        content: TextField(
                          controller: ctrl,
                          autofocus: true,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(
                            labelText: 'Group name',
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dCtx),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            onPressed: () {
                              if (ctrl.text.trim().isEmpty) return;
                              Navigator.pop(dCtx, ctrl.text.trim());
                            },
                            child: const Text('Create'),
                          ),
                        ],
                      ),
                    );
                    if (createdName == null || createdName.isEmpty) return;
                    final created = await service.create(
                      createdName,
                      standPoiIds: [stand.id],
                    );
                    groups = await service.loadAll();
                    selected.add(created.id);
                    if (ctx.mounted) setLocal(() {});
                  },
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('New group'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('stand-group-picker-save'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
  if (saved != true) return false;
  await service.setStandGroups(stand.id, selected);
  return true;
}

/// Compact bottom card shown on the map while a [StandGroup] is active.
class StandGroupMapCard extends StatelessWidget {
  final StandGroup group;
  final List<Poi> stands;
  final ValueChanged<Poi> onSelectStand;
  final VoidCallback onManageGroups;
  final VoidCallback onClose;

  const StandGroupMapCard({
    super.key,
    required this.group,
    required this.stands,
    required this.onSelectStand,
    required this.onManageGroups,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return Material(
      key: const ValueKey('stand-group-map-card'),
      color: const Color(0xF216181D),
      borderRadius: const BorderRadius.all(Radius.circular(20)),
      elevation: 12,
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 10, 14, 10 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.workspaces_outline,
                  color: Colors.orangeAccent,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    group.name,
                    key: const ValueKey('stand-group-card-title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  '${stands.length} stand${stands.length == 1 ? '' : 's'}',
                  style: const TextStyle(
                    color: Colors.orangeAccent,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  key: const ValueKey('stand-group-card-manage'),
                  tooltip: 'Manage stand groups',
                  visualDensity: VisualDensity.compact,
                  onPressed: onManageGroups,
                  icon: const Icon(
                    Icons.tune,
                    color: Colors.white70,
                    size: 18,
                  ),
                ),
                IconButton(
                  key: const ValueKey('stand-group-card-close'),
                  tooltip: 'Close group view',
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                  icon: const Icon(
                    Icons.close,
                    color: Colors.white70,
                    size: 20,
                  ),
                ),
              ],
            ),
            if (stands.isNotEmpty) ...[
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final s in stands) ...[
                      ActionChip(
                        key: ValueKey('stand-group-chip-${s.id}'),
                        avatar: const Icon(
                          Icons.forest_outlined,
                          size: 15,
                          color: Colors.orangeAccent,
                        ),
                        label: Text(
                          s.displayName,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                          ),
                        ),
                        backgroundColor: const Color(0xFF232730),
                        side: const BorderSide(color: Colors.white24),
                        onPressed: () => onSelectStand(s),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
