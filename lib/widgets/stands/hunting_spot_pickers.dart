import 'package:flutter/material.dart';

import '../../models/hunting_spot.dart';
import '../../models/poi.dart';
import '../../services/hunting_spot_service.dart';
import '../../services/poi_service.dart';
import '../../services/stand_wind_service.dart';

/// Prompts the user to pick one [HuntingSpot] (e.g. to save a measurement or
/// ballistics calculation to). Automatically migrates existing stand POIs first
/// so every stand is offered. Returns the selected spot, or null on cancel.
Future<HuntingSpot?> showHuntingSpotPickerSheet(
  BuildContext context, {
  required String title,
  String? subtitle,
  HuntingSpotService? spotService,
  PoiService? poiService,
}) async {
  final spotsSvc = spotService ?? HuntingSpotService.instance;
  final poisSvc = poiService ?? PoiService();
  final pois = await poisSvc.loadAll();
  await spotsSvc.syncFromStorage();
  // Only spots whose stand still exists and is a stand (orphans stay hidden).
  final spots = await spotsSvc.loadVisible(pois: pois);
  if (!context.mounted) return null;

  final poiById = {for (final p in pois) p.id: p};
  final items = <(HuntingSpot, Poi)>[
    for (final s in spots)
      if (poiById[s.standPoiId] != null) (s, poiById[s.standPoiId]!),
  ];

  return showModalBottomSheet<HuntingSpot>(
    context: context,
    backgroundColor: Colors.grey[900],
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.65,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  subtitle,
                  style: const TextStyle(color: Colors.white60, fontSize: 13),
                ),
              ),
            if (items.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No hunting spots yet. Drop a Tree Stand, Blind, or Coyote Stand waypoint on the map first.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white60, fontSize: 14),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: items.length,
                  itemBuilder: (_, i) {
                    final (spot, stand) = items[i];
                    final displayName =
                        spot.name?.trim().isNotEmpty == true
                        ? spot.name!
                        : stand.displayName;
                    final parts = <String>[
                      stand.waypointType.label,
                      if (spot.linkedPoiIds.isNotEmpty)
                        '${spot.linkedPoiIds.length} POI${spot.linkedPoiIds.length == 1 ? '' : 's'}',
                      if (spot.measurements.isNotEmpty)
                        '${spot.measurements.length} meas.',
                      if (spot.ballisticSolutions.isNotEmpty)
                        '${spot.ballisticSolutions.length} shot${spot.ballisticSolutions.length == 1 ? '' : 's'}',
                    ];
                    return ListTile(
                      key: ValueKey('pick-spot-${spot.id}'),
                      leading: const Icon(
                        Icons.forest_outlined,
                        color: Colors.orangeAccent,
                      ),
                      title: Text(
                        displayName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        parts.join(' · '),
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 12,
                        ),
                      ),
                      trailing: const Icon(
                        Icons.chevron_right,
                        color: Colors.white38,
                      ),
                      onTap: () => Navigator.pop(ctx, spot),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Multi-select sheet for choosing which non-stand POIs are linked to [spot].
/// Returns the updated list of linked POI ids, or null on cancel.
Future<List<String>?> showLinkPoisToSpotSheet(
  BuildContext context, {
  required HuntingSpot spot,
  required Poi stand,
  required List<Poi> allPois,
}) async {
  final candidates = allPois
      .where(
        (p) =>
            p.id != spot.standPoiId &&
            p.id != spot.parkingPoiId &&
            !StandWindService.isStand(p),
      )
      .toList()
    ..sort(
      (a, b) => a.displayName.toLowerCase().compareTo(
        b.displayName.toLowerCase(),
      ),
    );
  final selected = {...spot.linkedPoiIds};

  return showModalBottomSheet<List<String>>(
    context: context,
    backgroundColor: Colors.grey[900],
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.72,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(
                  'Linked Waypoints · ${stand.displayName}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Associate tracks, scrapes, trail cams, or other waypoints with this hunting spot.',
                  style: TextStyle(color: Colors.white60, fontSize: 12.5),
                ),
              ),
              if (candidates.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'No other waypoints saved yet.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white60),
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: candidates.length,
                    itemBuilder: (_, i) {
                      final p = candidates[i];
                      final checked = selected.contains(p.id);
                      return CheckboxListTile(
                        key: ValueKey('link-poi-${p.id}'),
                        value: checked,
                        activeColor: Colors.orangeAccent,
                        checkColor: Colors.black,
                        title: Text(
                          p.displayName,
                          style: const TextStyle(color: Colors.white),
                        ),
                        subtitle: Text(
                          p.waypointType.label,
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 12,
                          ),
                        ),
                        onChanged: (v) => setState(() {
                          if (v == true) {
                            selected.add(p.id);
                          } else {
                            selected.remove(p.id);
                          }
                        }),
                      );
                    },
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white30),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton(
                        key: const ValueKey('link-pois-save'),
                        onPressed: () => Navigator.pop(ctx, selected.toList()),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.orangeAccent,
                          foregroundColor: Colors.black,
                        ),
                        child: Text('Save (${selected.length})'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Multi-select sheet for linking one non-stand [poi] to one or more
/// [HuntingSpot]s. Returns the updated set of spot ids, or null on cancel.
Future<Set<String>?> showLinkPoiToSpotsSheet(
  BuildContext context, {
  required Poi poi,
  required List<HuntingSpot> spots,
  required List<Poi> allPois,
}) async {
  final poiById = {for (final p in allPois) p.id: p};
  final items = <(HuntingSpot, Poi)>[
    for (final s in spots)
      if (s.standPoiId != poi.id && poiById[s.standPoiId] != null)
        (s, poiById[s.standPoiId]!),
  ];
  final selected = <String>{
    for (final (s, _) in items)
      if (s.linkedPoiIds.contains(poi.id)) s.id,
  };

  return showModalBottomSheet<Set<String>>(
    context: context,
    backgroundColor: Colors.grey[900],
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.65,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(
                  'Link "${poi.displayName}" to Hunting Spots',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (items.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'No hunting spots yet. Drop a Tree Stand or Blind on the map first.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white60),
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: items.length,
                    itemBuilder: (_, i) {
                      final (spot, stand) = items[i];
                      final name =
                          spot.name?.trim().isNotEmpty == true
                          ? spot.name!
                          : stand.displayName;
                      return CheckboxListTile(
                        key: ValueKey('link-spot-${spot.id}'),
                        value: selected.contains(spot.id),
                        activeColor: Colors.orangeAccent,
                        checkColor: Colors.black,
                        title: Text(
                          name,
                          style: const TextStyle(color: Colors.white),
                        ),
                        subtitle: Text(
                          StandWindService.isStand(stand)
                              ? stand.waypointType.label
                              : 'Hunting Spot',
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 12,
                          ),
                        ),
                        onChanged: (v) => setState(() {
                          if (v == true) {
                            selected.add(spot.id);
                          } else {
                            selected.remove(spot.id);
                          }
                        }),
                      );
                    },
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white30),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton(
                        key: const ValueKey('link-poi-spots-save'),
                        onPressed: () => Navigator.pop(ctx, selected),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.orangeAccent,
                          foregroundColor: Colors.black,
                        ),
                        child: const Text('Save'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Optional label prompt when saving a measurement or ballistics solution to a
/// hunting spot. Returns the trimmed label (or [defaultLabel] if cleared), or
/// null on cancel.
Future<String?> showSaveToSpotLabelDialog(
  BuildContext context, {
  required String title,
  required String defaultLabel,
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) =>
        _SaveToSpotLabelDialog(title: title, defaultLabel: defaultLabel),
  );
}

class _SaveToSpotLabelDialog extends StatefulWidget {
  final String title;
  final String defaultLabel;

  const _SaveToSpotLabelDialog({required this.title, required this.defaultLabel});

  @override
  State<_SaveToSpotLabelDialog> createState() => _SaveToSpotLabelDialogState();
}

class _SaveToSpotLabelDialogState extends State<_SaveToSpotLabelDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.defaultLabel,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final t = _controller.text.trim();
    Navigator.pop(context, t.isEmpty ? widget.defaultLabel : t);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.grey[900],
      title: Text(widget.title, style: const TextStyle(color: Colors.white)),
      content: TextField(
        key: const ValueKey('save-to-spot-label-field'),
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        style: const TextStyle(color: Colors.white),
        decoration: const InputDecoration(
          labelText: 'Label',
          labelStyle: TextStyle(color: Colors.white70),
          hintText: 'e.g. Ridge to food plot',
          hintStyle: TextStyle(color: Colors.white38),
          enabledBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: Colors.white24),
          ),
          focusedBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: Colors.orangeAccent),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: const ValueKey('save-to-spot-confirm'),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.orangeAccent,
            foregroundColor: Colors.black,
          ),
          onPressed: _submit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
