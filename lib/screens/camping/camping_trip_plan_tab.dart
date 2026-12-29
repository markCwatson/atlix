import 'package:flutter/material.dart';

import '../../models/camping_trip.dart';
import '../../models/gpx_route.dart';
import '../../models/hike_track.dart';
import '../../models/poi.dart';
import '../../models/waypoint_types.dart';
import '../../services/camping/camping_forecast.dart';
import '../../services/camping/camping_trip_links.dart';
import '../../services/units.dart';
import '../map/waypoint_editor_sheet.dart' show WaypointGlyph;
import '../trip_detail_screen.dart' show TripLinkSources;

/// Applies a change to the latest copy of the trip and saves it.
typedef CampingTripUpdate =
    Future<void> Function(CampingTrip Function(CampingTrip trip) change);

/// Waypoint types offered first when dropping one for a trip.
const campingWaypointTypes = ['parking', 'camp', 'water', 'trailhead'];

const _routeColor = Color(0xFFE040FB);

/// Day plans, routes and waypoints of a camping trip.
class CampingTripPlanTab extends StatefulWidget {
  final CampingTrip trip;
  final Units units;
  final CampingTripUpdate onUpdate;
  final VoidCallback onSetStartDate;
  final TripLinkSources? sources;

  /// Hands a map action to the main map. Null hides the map actions.
  final ValueChanged<CampingTripMapRequest>? onMapAction;

  /// Picks and imports a GPX file, returning the saved route.
  final Future<GpxRoute?> Function()? onImportGpx;

  const CampingTripPlanTab({
    super.key,
    required this.trip,
    required this.onUpdate,
    required this.onSetStartDate,
    this.units = Units.imperial,
    this.sources,
    this.onMapAction,
    this.onImportGpx,
  });

  @override
  State<CampingTripPlanTab> createState() => _CampingTripPlanTabState();
}

class _CampingTripPlanTabState extends State<CampingTripPlanTab>
    with AutomaticKeepAliveClientMixin {
  late final TripLinkSources _sources =
      widget.sources ?? TripLinkSources.device();
  List<GpxRoute> _routes = const [];
  List<HikeTrack> _hikes = const [];
  List<Poi> _pois = const [];
  bool _loaded = false;

  @override
  bool get wantKeepAlive => true;

  CampingTrip get _trip => widget.trip;

  @override
  void initState() {
    super.initState();
    _load();
  }

  static Future<List<T>> _safe<T>(Future<List<T>> Function() load) async {
    try {
      return await load();
    } catch (_) {
      return <T>[];
    }
  }

  Future<void> _load() async {
    final routes = await _safe(_sources.routes);
    final hikes = await _safe(_sources.hikes);
    final pois = await _safe(_sources.waypoints);
    if (!mounted) return;
    setState(() {
      _routes = routes;
      _hikes = hikes;
      _pois = pois;
      _loaded = true;
    });
  }

  CampingTripMapContent get _links => CampingTripMapContent.of(
    _trip,
    routes: _routes,
    hikes: _hikes,
    waypoints: _pois,
  );

  String _routeDetail(GpxRoute r) =>
      'Route · ${widget.units.distance(campingRouteLength(r), precise: true)}';

  String _hikeDetail(HikeTrack h) =>
      'Saved hike · ${widget.units.distance(h.totalDistanceMeters, precise: true)}';

  Future<T?> _sheet<T>(WidgetBuilder builder) => showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.grey[900],
    builder: builder,
  );

  void _map(CampingTripMapAction action, {String? typeId}) => widget.onMapAction
      ?.call(CampingTripMapRequest(action, _trip, waypointTypeId: typeId));

  // ── Routes ───────────────────────────────────────────────────────────

  Future<void> _addRoute() async {
    final choice = await _sheet<String>(
      (ctx) => _MenuSheet(
        title: 'Add a route or hike',
        items: [
          if (widget.onMapAction != null)
            (
              'camping-route-new',
              Icons.draw_outlined,
              'Draw a new route',
              'Plan it on the map and come back here',
            ),
          (
            'camping-route-existing',
            Icons.link,
            'Use a saved route or hike',
            'Routes you planned, imported GPX or recorded hikes',
          ),
          if (widget.onImportGpx != null)
            (
              'camping-route-import',
              Icons.file_open_outlined,
              'Import a GPX file',
              'Add a track from another app',
            ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'camping-route-new':
        _map(CampingTripMapAction.planRoute);
      case 'camping-route-existing':
        await _pickExistingRoute();
      case 'camping-route-import':
        final route = await widget.onImportGpx!();
        if (route == null || !mounted) return;
        setState(() {
          _routes = [route, ..._routes.where((r) => r.id != route.id)];
        });
        await widget.onUpdate((t) => t.withRoute(route.id));
    }
  }

  Future<void> _pickExistingRoute() async {
    await _load();
    if (!mounted) return;
    final links = _links;
    final haveRoutes = {for (final r in links.routes) r.id};
    final haveHikes = {for (final h in links.hikes) h.id};
    final options = <_PickOption>[
      for (final r in _routes)
        if (!haveRoutes.contains(r.id))
          _PickOption(
            'route:${r.id}',
            r.name,
            _routeDetail(r),
            const Icon(Icons.route, color: _routeColor),
          ),
      for (final h in _hikes)
        if (!haveHikes.contains(h.id))
          _PickOption(
            'hike:${h.id}',
            h.name,
            _hikeDetail(h),
            const Icon(Icons.hiking, color: Colors.orange),
          ),
    ];
    final picked = await _sheet<String>(
      (ctx) => _PickSheet(
        title: 'Saved routes and hikes',
        empty: 'No other saved routes or hikes yet.',
        options: options,
      ),
    );
    if (picked == null || !mounted) return;
    final id = picked.substring(picked.indexOf(':') + 1);
    await widget.onUpdate(
      (t) => picked.startsWith('route:') ? t.withRoute(id) : t.withHike(id),
    );
  }

  // ── Waypoints ────────────────────────────────────────────────────────

  Future<void> _addWaypoint() async {
    final choice = await _sheet<String>(
      (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _SheetTitle('Add a waypoint'),
              if (widget.onMapAction != null) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Text(
                    'Drop a new one on the map',
                    style: TextStyle(color: Colors.white60, fontSize: 13),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final id in [...campingWaypointTypes, 'location'])
                        ActionChip(
                          key: Key('camping-drop-$id'),
                          avatar: WaypointGlyph(
                            type: WaypointTypes.byId(id),
                            size: 18,
                            color: Colors.orangeAccent,
                          ),
                          label: Text(
                            id == 'location'
                                ? 'Other'
                                : WaypointTypes.byId(id).label,
                          ),
                          onPressed: () => Navigator.of(ctx).pop('drop:$id'),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 28),
              ],
              ListTile(
                key: const Key('camping-waypoint-existing'),
                leading: const Icon(Icons.link, color: Colors.orangeAccent),
                title: const Text('Use a saved waypoint'),
                subtitle: const Text(
                  'One already on your map',
                  style: TextStyle(fontSize: 12),
                ),
                onTap: () => Navigator.of(ctx).pop('existing'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice.startsWith('drop:')) {
      _map(CampingTripMapAction.dropWaypoint, typeId: choice.substring(5));
      return;
    }
    await _load();
    if (!mounted) return;
    int rank(Poi p) {
      final i = campingWaypointTypes.indexOf(p.typeId);
      return i < 0 ? campingWaypointTypes.length : i;
    }

    final have = _trip.waypointIds.toSet();
    final options = _pois.where((p) => !have.contains(p.id)).toList()
      ..sort((a, b) {
        final c = rank(a).compareTo(rank(b));
        return c != 0 ? c : a.displayName.compareTo(b.displayName);
      });
    final picked = await _sheet<String>(
      (ctx) => _PickSheet(
        title: 'Saved waypoints',
        empty: 'No other saved waypoints yet.',
        options: [
          for (final p in options)
            _PickOption(p.id, p.displayName, p.waypointType.label, _glyph(p)),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    await widget.onUpdate((t) => t.withWaypoint(picked));
  }

  Widget _glyph(Poi p) =>
      WaypointGlyph(type: p.waypointType, size: 22, color: p.color);

  // ── Days ─────────────────────────────────────────────────────────────

  String _dayTitle(int n) {
    final date = _trip.dayDate(n);
    return date == null ? 'Day $n' : 'Day $n · ${formatCampingDay(date)}';
  }

  String? _dayContext(int n) {
    final nights = _trip.nights;
    if (n <= nights.length) return 'Night at ${nights[n - 1].campName}';
    if (nights.isNotEmpty && n == nights.length + 1) return 'Heading home';
    if (n > _trip.dayCount) return 'After the trip ends';
    return null;
  }

  Future<void> _editDay(int n) async {
    if (!_loaded) await _load();
    if (!mounted) return;
    final links = _links;
    final result = await _sheet<CampingTripDay>(
      (ctx) => _DayEditor(
        title: _dayTitle(n),
        plan: _trip.day(n),
        routes: links.routes,
        hikes: links.hikes,
        routeDetail: _routeDetail,
        hikeDetail: _hikeDetail,
      ),
    );
    if (result == null || !mounted) return;
    await widget.onUpdate((t) => t.withDay(result));
  }

  // ── Build ────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final links = _links;
    const header = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);
    return ListView(
      key: const Key('camping-plan-tab'),
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        24 + MediaQuery.of(context).padding.bottom,
      ),
      children: [
        if (widget.onMapAction != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OutlinedButton.icon(
              key: const Key('camping-show-on-map'),
              onPressed: campingTripHasMapContent(_trip)
                  ? () => _map(CampingTripMapAction.showOnMap)
                  : null,
              icon: const Icon(Icons.map_outlined),
              label: const Text('Show trip on map'),
            ),
          ),
        _section(
          title: 'Routes and hikes',
          addKey: 'camping-add-route',
          onAdd: _addRoute,
          empty: 'Add the hikes and routes you plan to do.',
          children: [
            for (final r in links.routes)
              _linkTile(
                key: 'camping-route-${r.id}',
                leading: const Icon(Icons.route, color: _routeColor),
                title: r.name,
                subtitle: _withDays(_routeDetail(r), routeId: r.id),
                onRemove: () => widget.onUpdate((t) => t.withoutRoute(r.id)),
              ),
            for (final h in links.hikes)
              _linkTile(
                key: 'camping-hike-${h.id}',
                leading: const Icon(Icons.hiking, color: Colors.orange),
                title: h.name,
                subtitle: _withDays(_hikeDetail(h), hikeId: h.id),
                onRemove: () => widget.onUpdate((t) => t.withoutHike(h.id)),
              ),
          ],
        ),
        _section(
          title: 'Waypoints',
          addKey: 'camping-add-waypoint',
          onAdd: _addWaypoint,
          empty: 'Mark parking, your campsite and water sources.',
          children: [
            for (final p in links.waypoints)
              _linkTile(
                key: 'camping-waypoint-${p.id}',
                leading: _glyph(p),
                title: p.displayName,
                subtitle: p.waypointType.label,
                onRemove: () => widget.onUpdate((t) => t.withoutWaypoint(p.id)),
              ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 8, 4, 4),
          child: Text('Day by day', style: header),
        ),
        if (_trip.startDate == null)
          Card(
            child: ListTile(
              key: const Key('camping-days-start-date'),
              leading: const Icon(Icons.event, color: Colors.orangeAccent),
              title: const Text('Set start date'),
              subtitle: const Text(
                'Dates each day of the trip.',
                style: TextStyle(fontSize: 12),
              ),
              onTap: widget.onSetStartDate,
            ),
          ),
        for (var n = 1; n <= _trip.plannedDayCount; n++) _dayCard(n, links),
      ],
    );
  }

  String _withDays(String base, {String? routeId, String? hikeId}) {
    final on = [
      for (final d in _trip.days)
        if ((routeId != null && d.routeIds.contains(routeId)) ||
            (hikeId != null && d.hikeIds.contains(hikeId)))
          d.dayNumber,
    ];
    if (on.isEmpty) return base;
    return '$base · Day ${on.join(', ')}';
  }

  Widget _section({
    required String title,
    required String addKey,
    required VoidCallback onAdd,
    required String empty,
    required List<Widget> children,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton.icon(
                  key: Key(addKey),
                  onPressed: onAdd,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add'),
                ),
              ],
            ),
          ),
          Card(
            child: children.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      _loaded ? empty : 'Loading…',
                      style: const TextStyle(color: Colors.white54),
                    ),
                  )
                : Column(children: children),
          ),
        ],
      ),
    );
  }

  Widget _linkTile({
    required String key,
    required Widget leading,
    required String title,
    required String subtitle,
    required VoidCallback onRemove,
  }) => ListTile(
    key: Key(key),
    contentPadding: const EdgeInsets.only(left: 16, right: 4),
    leading: SizedBox(width: 24, height: 24, child: Center(child: leading)),
    title: Text(title),
    // A waypoint still named after its type needs no second line.
    subtitle: subtitle.trim().toLowerCase() == title.trim().toLowerCase()
        ? null
        : Text(subtitle, style: const TextStyle(fontSize: 12)),
    trailing: IconButton(
      key: Key('$key-remove'),
      tooltip: 'Remove from trip',
      icon: const Icon(Icons.close, size: 18),
      onPressed: onRemove,
    ),
  );

  Widget _dayCard(int n, CampingTripMapContent links) {
    final plan = _trip.day(n);
    final routes = resolveCampingLinks(
      plan.routeIds,
      links.routes,
      (r) => r.id,
    );
    final hikes = resolveCampingLinks(plan.hikeIds, links.hikes, (h) => h.id);
    final where = _dayContext(n);
    final note = plan.note.trim();
    final blank = note.isEmpty && routes.isEmpty && hikes.isEmpty;
    return Card(
      key: Key('camping-day-$n'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _editDay(n),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _dayTitle(n),
                      style: const TextStyle(
                        color: Colors.orangeAccent,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (where != null)
                      Text(
                        where,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 12,
                        ),
                      ),
                    const SizedBox(height: 6),
                    if (blank)
                      const Text(
                        'Tap to plan this day',
                        style: TextStyle(color: Colors.white38),
                      )
                    else ...[
                      if (note.isNotEmpty) Text(note),
                      for (final r in routes)
                        _dayLink(Icons.route, _routeColor, r.name),
                      for (final h in hikes)
                        _dayLink(Icons.hiking, Colors.orange, h.name),
                    ],
                  ],
                ),
              ),
              const Icon(Icons.edit_outlined, size: 18, color: Colors.white38),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dayLink(IconData icon, Color color, String name) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(child: Text(name, style: const TextStyle(fontSize: 13))),
      ],
    ),
  );
}

class _SheetTitle extends StatelessWidget {
  final String text;
  const _SheetTitle(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
    child: Text(
      text,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
    ),
  );
}

class _MenuSheet extends StatelessWidget {
  final String title;
  final List<(String, IconData, String, String)> items;
  const _MenuSheet({required this.title, required this.items});

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SheetTitle(title),
        for (final (key, icon, label, detail) in items)
          ListTile(
            key: Key(key),
            leading: Icon(icon, color: Colors.orangeAccent),
            title: Text(label),
            subtitle: Text(detail, style: const TextStyle(fontSize: 12)),
            onTap: () => Navigator.of(context).pop(key),
          ),
        const SizedBox(height: 8),
      ],
    ),
  );
}

class _PickOption {
  final String id;
  final String title;
  final String detail;
  final Widget leading;
  const _PickOption(this.id, this.title, this.detail, this.leading);
}

class _PickSheet extends StatefulWidget {
  final String title;
  final String empty;
  final List<_PickOption> options;
  const _PickSheet({
    required this.title,
    required this.empty,
    required this.options,
  });

  @override
  State<_PickSheet> createState() => _PickSheetState();
}

class _PickSheetState extends State<_PickSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final shown = widget.options
        .where(
          (o) =>
              q.isEmpty ||
              o.title.toLowerCase().contains(q) ||
              o.detail.toLowerCase().contains(q),
        )
        .toList();
    final media = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.6),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SheetTitle(widget.title),
              if (widget.options.length > 6)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    key: const Key('camping-pick-search'),
                    decoration: const InputDecoration(
                      hintText: 'Search',
                      prefixIcon: Icon(Icons.search),
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
              if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  child: Text(
                    widget.options.isEmpty ? widget.empty : 'No matches.',
                    style: const TextStyle(color: Colors.white54),
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: shown.length,
                    itemBuilder: (_, i) {
                      final o = shown[i];
                      return ListTile(
                        key: Key('camping-pick-${o.id}'),
                        leading: SizedBox(
                          width: 24,
                          height: 24,
                          child: Center(child: o.leading),
                        ),
                        title: Text(o.title),
                        subtitle: Text(
                          o.detail,
                          style: const TextStyle(fontSize: 12),
                        ),
                        onTap: () => Navigator.of(context).pop(o.id),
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
}

class _DayEditor extends StatefulWidget {
  final String title;
  final CampingTripDay plan;
  final List<GpxRoute> routes;
  final List<HikeTrack> hikes;
  final String Function(GpxRoute) routeDetail;
  final String Function(HikeTrack) hikeDetail;

  const _DayEditor({
    required this.title,
    required this.plan,
    required this.routes,
    required this.hikes,
    required this.routeDetail,
    required this.hikeDetail,
  });

  @override
  State<_DayEditor> createState() => _DayEditorState();
}

class _DayEditorState extends State<_DayEditor> {
  late final _note = TextEditingController(text: widget.plan.note);
  // Links to routes that are gone are dropped when the day is saved again.
  late final Set<String> _routes = {
    for (final r in widget.routes)
      if (widget.plan.routeIds.contains(r.id)) r.id,
  };
  late final Set<String> _hikes = {
    for (final h in widget.hikes)
      if (widget.plan.hikeIds.contains(h.id)) h.id,
  };

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _save() => Navigator.of(context).pop(
    CampingTripDay(
      dayNumber: widget.plan.dayNumber,
      note: _note.text.trim(),
      routeIds: [
        for (final r in widget.routes)
          if (_routes.contains(r.id)) r.id,
      ],
      hikeIds: [
        for (final h in widget.hikes)
          if (_hikes.contains(h.id)) h.id,
      ],
    ),
  );

  Widget _check(
    String key,
    String id,
    String title,
    String detail,
    Set<String> set,
  ) => CheckboxListTile(
    key: Key(key),
    dense: true,
    controlAffinity: ListTileControlAffinity.leading,
    value: set.contains(id),
    title: Text(title),
    subtitle: Text(detail),
    onChanged: (v) => setState(() {
      if (v == true) {
        set.add(id);
      } else {
        set.remove(id);
      }
    }),
  );

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final none = widget.routes.isEmpty && widget.hikes.isEmpty;
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SheetTitle(widget.title),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  key: const Key('camping-day-note'),
                  controller: _note,
                  minLines: 2,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Plans for the day',
                    hintText: 'e.g. Set up camp, then a swim at the lake',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(
                  'Hikes for this day',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              if (none)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Text(
                    'Add a route or hike to the trip to link it here.',
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
              for (final r in widget.routes)
                _check(
                  'camping-day-route-${r.id}',
                  r.id,
                  r.name,
                  widget.routeDetail(r),
                  _routes,
                ),
              for (final h in widget.hikes)
                _check(
                  'camping-day-hike-${h.id}',
                  h.id,
                  h.name,
                  widget.hikeDetail(h),
                  _hikes,
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const Key('camping-day-save'),
                      onPressed: _save,
                      child: const Text('Save'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
