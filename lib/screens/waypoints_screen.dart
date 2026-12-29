import 'package:flutter/material.dart';

import '../models/poi.dart';
import '../models/waypoint_colors.dart';
import '../services/backup/share_data.dart';
import '../services/poi_service.dart';
import '../widgets/share_selection.dart';
import 'map/waypoint_editor_sheet.dart' show WaypointGlyph;
import 'share_items_screen.dart';

/// Every saved waypoint, for finding one or sharing several.
class WaypointsScreen extends StatefulWidget {
  final PoiService? service;

  /// Shows a waypoint on the map. Without it a tap selects the waypoint.
  final ValueChanged<Poi>? onOpen;

  /// Starts in selection mode with this waypoint picked.
  final String? preselect;

  const WaypointsScreen({super.key, this.service, this.onOpen, this.preselect});

  @override
  State<WaypointsScreen> createState() => _WaypointsScreenState();
}

class _WaypointsScreenState extends State<WaypointsScreen>
    with ShareSelectionState {
  @override
  String get shareDomain => 'waypoints';

  late final PoiService _service = widget.service ?? PoiService();
  List<Poi>? _pois;
  String _query = '';

  @override
  void initState() {
    super.initState();
    if (widget.preselect != null) selection.start(widget.preselect);
    _load();
  }

  Future<void> _load() async {
    final pois = await _service.loadAll();
    pois.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    if (mounted) setState(() => _pois = pois);
  }

  List<Poi> get _visible {
    final q = _query.trim().toLowerCase();
    final all = _pois ?? const <Poi>[];
    if (q.isEmpty) return all;
    return [
      for (final p in all)
        if (p.displayName.toLowerCase().contains(q) ||
            p.waypointType.label.toLowerCase().contains(q) ||
            (p.note ?? '').toLowerCase().contains(q))
          p,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final pois = _pois;
    final visible = _visible;
    final shown = {for (final p in visible) p.id};
    return Scaffold(
      backgroundColor: Colors.grey[900],
      appBar: selection.active
          ? ShareSelectionAppBar(
              controller: selection,
              // A search must not drop waypoints already picked.
              all: [
                for (final p in pois ?? const <Poi>[])
                  if (selection.contains(p.id) || shown.contains(p.id)) p.id,
              ],
            )
          : AppBar(
              title: const Text('Waypoints'),
              backgroundColor: Colors.grey[850],
              foregroundColor: Colors.white,
              actions: [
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
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: TextField(
                    key: const Key('waypoints-search'),
                    onChanged: (v) => setState(() => _query = v),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Search waypoints',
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
                        'Long-press a waypoint to select several to share.',
                        style: TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    itemCount: visible.length,
                    itemBuilder: (context, i) {
                      final p = visible[i];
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
                            '${p.waypointType.label} • '
                            '${p.latitude.toStringAsFixed(4)}, '
                            '${p.longitude.toStringAsFixed(4)}'
                            '${p.photoPaths.isEmpty ? '' : ' • ${p.photoPaths.length} photo${p.photoPaths.length == 1 ? '' : 's'}'}',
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
