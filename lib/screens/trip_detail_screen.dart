import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../widgets/share_selection.dart';
import '../blocs/trip_session_cubit.dart';
import '../models/gpx_route.dart';
import '../models/hike_track.dart';
import '../models/poi.dart';
import '../models/trip.dart';
import '../services/gpx/gpx_route_service.dart';
import '../services/hike_track_service.dart';
import '../services/offline_region_service.dart';
import '../services/poi_service.dart';
import '../services/trip_service.dart';
import 'trips_screen.dart';

/// Where the trip screen finds hikes, waypoints and offline regions to link.
class TripLinkSources {
  final Future<List<HikeTrack>> Function() hikes;
  final Future<List<Poi>> Function() waypoints;
  final Future<List<String>> Function() offlineRegions;
  final Future<List<GpxRoute>> Function() routes;

  const TripLinkSources({
    required this.hikes,
    required this.waypoints,
    required this.offlineRegions,
    this.routes = _noRoutes,
  });

  static Future<List<GpxRoute>> _noRoutes() async => const [];

  factory TripLinkSources.device() => TripLinkSources(
    hikes: () => HikeTrackService().loadAll(),
    waypoints: () => PoiService().loadAll(),
    offlineRegions: () async =>
        (await OfflineRegionService().listRegions()).map((r) => r.id).toList(),
    routes: () => GpxRouteService().loadAll(),
  );
}

/// A trip: packing checklist plus linked hikes, waypoints and offline maps.
class TripDetailScreen extends StatefulWidget {
  final String tripId;
  final TripService? service;
  final TripLinkSources? sources;

  const TripDetailScreen({
    super.key,
    required this.tripId,
    this.service,
    this.sources,
  });

  @override
  State<TripDetailScreen> createState() => _TripDetailScreenState();
}

class _TripDetailScreenState extends State<TripDetailScreen> {
  late final TripService _service = widget.service ?? TripService();
  late final TripLinkSources _sources =
      widget.sources ?? TripLinkSources.device();
  final _newItem = TextEditingController();

  Trip? _trip;
  bool _missing = false;
  List<HikeTrack> _hikes = const [];
  List<Poi> _pois = const [];
  List<GpxRoute> _routes = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _newItem.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final trip = await _service.load(widget.tripId);
    final hikes = await _safe(_sources.hikes);
    final pois = await _safe(_sources.waypoints);
    final routes = await _safe(_sources.routes);
    if (!mounted) return;
    setState(() {
      _routes = routes;
      _trip = trip;
      _missing = trip == null;
      _hikes = hikes;
      _pois = pois;
    });
  }

  static Future<List<T>> _safe<T>(Future<List<T>> Function() load) async {
    try {
      return await load();
    } catch (_) {
      return <T>[];
    }
  }

  Future<void> _apply(Future<Trip?> Function() change) async {
    final updated = await change();
    if (mounted && updated != null) setState(() => _trip = updated);
  }

  // ── Map actions ─────────────────────────────────────────────────────

  TripSessionCubit? get _session {
    try {
      return context.read<TripSessionCubit>();
    } catch (_) {
      return null;
    }
  }

  /// Hands [action] to the map and returns to it.
  void _toMap(TripMapAction action) {
    final session = _session;
    final trip = _trip;
    if (session == null || trip == null) return;
    session.request(action, trip: trip);
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  Future<void> _toggleShown(bool show) async {
    final session = _session;
    final trip = _trip;
    if (session == null || trip == null) return;
    if (show) {
      await session.showOnMap(trip.id);
    } else {
      session.hideFromMap();
    }
    if (mounted) setState(() {});
  }

  Widget _mapActions(Trip trip) {
    final session = _session;
    if (session == null) return const SizedBox.shrink();
    final shown = session.isShown(trip.id);
    return Material(
      color: Colors.grey[850],
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.icon(
              key: const ValueKey('trip-start'),
              style: FilledButton.styleFrom(backgroundColor: Colors.teal),
              onPressed: () => _toMap(TripMapAction.start),
              icon: const Icon(Icons.play_arrow),
              label: Text(
                trip.routeIds.isEmpty
                    ? 'Start Trip'
                    : 'Start Trip · Follow Route',
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    key: const ValueKey('trip-add-waypoint'),
                    onPressed: () => _toMap(TripMapAction.placeWaypoint),
                    icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                    label: const Text('Add waypoint on map'),
                  ),
                ),
                Expanded(
                  child: TextButton.icon(
                    key: const ValueKey('trip-plan-route'),
                    onPressed: () => _toMap(TripMapAction.planRoute),
                    icon: const Icon(Icons.edit_road, size: 18),
                    label: const Text('Plan route'),
                  ),
                ),
              ],
            ),
            SwitchListTile(
              key: const ValueKey('trip-show-on-map'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              activeThumbColor: Colors.tealAccent,
              title: const Text(
                'Show on map',
                style: TextStyle(color: Colors.white),
              ),
              subtitle: const Text(
                "Highlight this trip's waypoints, routes and hikes",
                style: TextStyle(color: Colors.white38, fontSize: 12),
              ),
              value: shown,
              onChanged: _toggleShown,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickRoutes() async {
    final picked = await _pickMany(
      title: 'Routes',
      options: [
        for (final r in _routes) (id: r.id, label: r.name, detail: null),
      ],
      selected: _trip!.routeIds.toSet(),
      emptyText: 'No routes yet. Use Plan route or import a GPX file.',
    );
    if (picked == null) return;
    await _apply(
      () => _service.update(
        widget.tripId,
        (t) => t.copyWith(routeIds: _ordered(t.routeIds, picked)),
      ),
    );
  }

  // ── Actions ─────────────────────────────────────────────────────────

  Future<void> _edit() async {
    final trip = _trip!;
    final draft = await showTripEditor(context, initial: trip);
    if (draft == null) return;
    await _apply(
      () => _service.update(
        trip.id,
        (t) => t.copyWith(
          name: draft.name.trim().isEmpty ? t.name : draft.name.trim(),
          startDate: draft.startDate,
          endDate: draft.endDate,
          clearEndDate: draft.endDate == null,
          notes: draft.notes.trim(),
        ),
      ),
    );
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: Colors.grey[850],
        title: const Text(
          'Delete Trip?',
          style: TextStyle(color: Colors.white),
        ),
        content: const Text(
          'Linked hikes, waypoints and maps are kept.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _service.delete(widget.tripId);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _addItem() async {
    final name = _newItem.text;
    _newItem.clear();
    await _apply(() => _service.addItem(widget.tripId, name));
  }

  Future<void> _addTemplate() async {
    final template = await showModalBottomSheet<PackingTemplate>(
      context: context,
      backgroundColor: Colors.grey[900],
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Add from template',
                style: TextStyle(color: Colors.white, fontSize: 16),
              ),
            ),
            for (final t in PackingTemplates.all)
              ListTile(
                title: Text(
                  t.name,
                  style: const TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  '${t.items.length} items · already-listed items are skipped',
                  style: const TextStyle(color: Colors.white38, fontSize: 12),
                ),
                onTap: () => Navigator.pop(ctx, t),
              ),
          ],
        ),
      ),
    );
    if (template == null) return;
    await _apply(() => _service.applyTemplate(widget.tripId, template));
  }

  Future<void> _pickHikes() async {
    final picked = await _pickMany(
      title: 'Hikes',
      options: [
        for (final h in _hikes)
          (id: h.id, label: h.name, detail: formatTripDate(h.startTime)),
      ],
      selected: _trip!.hikeIds.toSet(),
      emptyText: 'No saved hikes yet.',
    );
    if (picked == null) return;
    await _apply(
      () => _service.update(
        widget.tripId,
        (t) => t.copyWith(hikeIds: _ordered(t.hikeIds, picked)),
      ),
    );
  }

  Future<void> _pickWaypoints() async {
    final picked = await _pickMany(
      title: 'Waypoints',
      options: [
        for (final p in _pois)
          (id: p.id, label: p.displayName, detail: p.waypointType.label),
      ],
      selected: _trip!.waypointIds.toSet(),
      emptyText: 'No saved waypoints yet.',
    );
    if (picked == null) return;
    await _apply(
      () => _service.update(
        widget.tripId,
        (t) => t.copyWith(waypointIds: _ordered(t.waypointIds, picked)),
      ),
    );
  }

  Future<void> _pickRegions() async {
    final regions = await _safe(_sources.offlineRegions);
    final current = _trip!.offlineRegionNames;
    final all = {...regions, ...current}.toList();
    if (!mounted) return;
    final picked = await _pickMany(
      title: 'Offline maps',
      options: [for (final r in all) (id: r, label: r, detail: null)],
      selected: current.toSet(),
      emptyText: 'No offline maps downloaded yet.',
    );
    if (picked == null) return;
    await _apply(
      () => _service.update(
        widget.tripId,
        (t) => t.copyWith(offlineRegionNames: _ordered(current, picked)),
      ),
    );
  }

  /// Keeps existing order, appends newly picked ids in option order.
  static List<String> _ordered(List<String> current, List<String> picked) => [
    ...current.where(picked.contains),
    ...picked.where((id) => !current.contains(id)),
  ];

  Future<List<String>?> _pickMany({
    required String title,
    required List<({String id, String label, String? detail})> options,
    required Set<String> selected,
    required String emptyText,
  }) {
    return showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final chosen = {...selected};
        return StatefulBuilder(
          builder: (ctx, setSheet) => SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.7,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 8, 4),
                    child: Row(
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, [
                            for (final o in options)
                              if (chosen.contains(o.id)) o.id,
                          ]),
                          child: const Text('Done'),
                        ),
                      ],
                    ),
                  ),
                  if (options.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        emptyText,
                        style: const TextStyle(color: Colors.white54),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final o in options)
                            CheckboxListTile(
                              value: chosen.contains(o.id),
                              activeColor: Colors.teal,
                              title: Text(
                                o.label,
                                style: const TextStyle(color: Colors.white),
                              ),
                              subtitle: o.detail == null
                                  ? null
                                  : Text(
                                      o.detail!,
                                      style: const TextStyle(
                                        color: Colors.white38,
                                      ),
                                    ),
                              onChanged: (v) => setSheet(() {
                                if (v == true) {
                                  chosen.add(o.id);
                                } else {
                                  chosen.remove(o.id);
                                }
                              }),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ── Build ───────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final trip = _trip;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: Colors.grey[900],
        appBar: AppBar(
          backgroundColor: Colors.grey[850],
          foregroundColor: Colors.white,
          title: Text(trip?.name ?? 'Trip'),
          actions: [
            if (trip != null) ...[
              ShareItemButton(domain: 'trips', id: trip.id),
              IconButton(
                icon: const Icon(Icons.edit_outlined),
                tooltip: 'Edit trip',
                onPressed: _edit,
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Delete trip',
                onPressed: _delete,
              ),
            ],
          ],
          bottom: trip == null
              ? null
              : const TabBar(
                  indicatorColor: Colors.teal,
                  labelColor: Colors.white,
                  unselectedLabelColor: Colors.white54,
                  tabs: [
                    Tab(text: 'Packing'),
                    Tab(text: 'Places'),
                  ],
                ),
        ),
        body: trip == null
            ? Center(
                child: _missing
                    ? const Text(
                        'This trip no longer exists.',
                        style: TextStyle(color: Colors.white54),
                      )
                    : const CircularProgressIndicator(color: Colors.teal),
              )
            : Column(
                children: [
                  _Header(trip: trip),
                  _mapActions(trip),
                  Expanded(
                    child: TabBarView(
                      children: [_packingTab(trip), _placesTab(trip)],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _packingTab(Trip trip) {
    final items = trip.packingList;
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  items.isEmpty
                      ? 'Nothing on the list yet'
                      : '${trip.packedCount} of ${items.length} packed',
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
              TextButton.icon(
                onPressed: _addTemplate,
                icon: const Icon(Icons.playlist_add, size: 18),
                label: const Text('Template'),
              ),
            ],
          ),
        ),
        if (items.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: trip.packingProgress,
                minHeight: 6,
                color: Colors.teal,
                backgroundColor: Colors.white12,
              ),
            ),
          ),
        const SizedBox(height: 4),
        for (final item in items)
          Dismissible(
            key: ValueKey('pack-${item.id}'),
            direction: DismissDirection.endToStart,
            background: Container(
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: 20),
              color: Colors.red.withAlpha(60),
              child: const Icon(Icons.delete_outline, color: Colors.white70),
            ),
            onDismissed: (_) =>
                _apply(() => _service.removeItem(widget.tripId, item.id)),
            child: CheckboxListTile(
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              activeColor: Colors.teal,
              value: item.isChecked,
              onChanged: (_) =>
                  _apply(() => _service.toggleItem(widget.tripId, item.id)),
              title: Text(
                item.name,
                style: TextStyle(
                  color: item.isChecked ? Colors.white38 : Colors.white,
                  decoration: item.isChecked
                      ? TextDecoration.lineThrough
                      : TextDecoration.none,
                ),
              ),
              subtitle: item.category == null
                  ? null
                  : Text(
                      item.category!,
                      style: const TextStyle(
                        color: Colors.white30,
                        fontSize: 11,
                      ),
                    ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
          child: TextField(
            key: const ValueKey('new-pack-item'),
            controller: _newItem,
            style: const TextStyle(color: Colors.white),
            textCapitalization: TextCapitalization.sentences,
            onSubmitted: (_) => _addItem(),
            decoration: InputDecoration(
              hintText: 'Add item',
              hintStyle: const TextStyle(color: Colors.white38),
              border: InputBorder.none,
              suffixIcon: IconButton(
                icon: const Icon(Icons.add, color: Colors.teal),
                onPressed: _addItem,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _placesTab(Trip trip) {
    final hikesById = {for (final h in _hikes) h.id: h};
    final poisById = {for (final p in _pois) p.id: p};
    // Records deleted since they were linked are simply not shown.
    final hikes = trip.hikeIds.where(hikesById.containsKey).toList();
    final pois = trip.waypointIds.where(poisById.containsKey).toList();
    final routesById = {for (final r in _routes) r.id: r};
    final routes = trip.routeIds.where(routesById.containsKey).toList();

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _LinkSection(
          title: 'Hikes',
          icon: Icons.directions_walk,
          onEdit: _pickHikes,
          rows: [
            for (final id in hikes)
              _LinkRow(
                label: hikesById[id]!.name,
                detail: formatTripDate(hikesById[id]!.startTime),
                onRemove: () =>
                    _apply(() => _service.detachHike(widget.tripId, id)),
              ),
          ],
        ),
        _LinkSection(
          title: 'Waypoints',
          icon: Icons.place_outlined,
          onEdit: _pickWaypoints,
          rows: [
            for (final id in pois)
              _LinkRow(
                label: poisById[id]!.displayName,
                detail: poisById[id]!.waypointType.label,
                onRemove: () =>
                    _apply(() => _service.detachWaypoint(widget.tripId, id)),
              ),
          ],
        ),
        _LinkSection(
          title: 'Routes',
          icon: Icons.route,
          onEdit: _pickRoutes,
          rows: [
            for (final id in routes)
              _LinkRow(
                label: routesById[id]!.name,
                detail: id == routes.first ? 'Primary route' : null,
                onRemove: () =>
                    _apply(() => _service.detachRoute(widget.tripId, id)),
              ),
          ],
        ),
        _LinkSection(
          title: 'Offline maps',
          icon: Icons.download_for_offline_outlined,
          onEdit: _pickRegions,
          rows: [
            for (final name in trip.offlineRegionNames)
              _LinkRow(
                label: name,
                onRemove: () =>
                    _apply(() => _service.detachRegion(widget.tripId, name)),
              ),
          ],
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  final Trip trip;
  const _Header({required this.trip});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      color: Colors.grey[850],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            formatTripDates(trip),
            style: const TextStyle(color: Colors.white70),
          ),
          if (trip.notes.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              trip.notes,
              style: const TextStyle(color: Colors.white54, fontSize: 13),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}

class _LinkSection extends StatelessWidget {
  final String title;
  final IconData icon;
  final VoidCallback onEdit;
  final List<_LinkRow> rows;

  const _LinkSection({
    required this.title,
    required this.icon,
    required this.onEdit,
    required this.rows,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
          child: Row(
            children: [
              Icon(icon, color: Colors.teal, size: 18),
              const SizedBox(width: 8),
              Text(
                rows.isEmpty ? title : '$title (${rows.length})',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              TextButton(onPressed: onEdit, child: const Text('Choose')),
            ],
          ),
        ),
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(42, 0, 16, 4),
            child: Text(
              'None linked',
              style: TextStyle(color: Colors.white30, fontSize: 13),
            ),
          )
        else
          ...rows,
      ],
    );
  }
}

class _LinkRow extends StatelessWidget {
  final String label;
  final String? detail;
  final VoidCallback onRemove;

  const _LinkRow({required this.label, required this.onRemove, this.detail});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: 42, right: 4),
      title: Text(label, style: const TextStyle(color: Colors.white)),
      subtitle: detail == null
          ? null
          : Text(detail!, style: const TextStyle(color: Colors.white38)),
      trailing: IconButton(
        icon: const Icon(Icons.close, size: 18, color: Colors.white38),
        tooltip: 'Remove',
        onPressed: onRemove,
      ),
    );
  }
}
