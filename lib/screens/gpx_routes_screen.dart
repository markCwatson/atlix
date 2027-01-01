import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../blocs/gpx_route_cubit.dart';
import '../blocs/trip_session_cubit.dart';
import '../blocs/units_cubit.dart';
import '../models/gpx_route.dart';
import '../services/gpx/gpx_files.dart';
import '../services/gpx/kmz_export.dart';
import '../services/gpx/gpx_parser.dart';
import '../services/gpx/gpx_waypoint_importer.dart';
import '../services/poi_service.dart';
import '../services/waypoint_folder_service.dart';
import '../services/gpx/route_math.dart';
import '../services/backup/share_data.dart';
import '../widgets/app_notification.dart';
import '../widgets/share_selection.dart';
import 'share_items_screen.dart';

/// Imported GPX routes: import, show on map, export, download, delete.
class GpxRoutesScreen extends StatefulWidget {
  const GpxRoutesScreen({super.key});

  @override
  State<GpxRoutesScreen> createState() => _GpxRoutesScreenState();
}

class _GpxRoutesScreenState extends State<GpxRoutesScreen>
    with ShareSelectionState {
  @override
  String get shareDomain => 'gpx_routes';

  @override
  Widget build(BuildContext context) {
    final ids = [
      for (final r in context.watch<GpxRouteCubit>().state.routes) r.id,
    ];
    return Scaffold(
      backgroundColor: Colors.grey[900],
      appBar: selection.active
          ? ShareSelectionAppBar(controller: selection, all: ids)
          : AppBar(
              backgroundColor: Colors.grey[900],
              title: const Text('Routes'),
              actions: [
                if (ids.isNotEmpty) ShareSelectButton(selection),
                if (_session(context) != null)
                  IconButton(
                    key: const ValueKey('routes-plan'),
                    tooltip: 'Plan a route on the map',
                    icon: const Icon(Icons.edit_road),
                    onPressed: () => _toMap(context, TripMapAction.planRoute),
                  ),
                IconButton(
                  tooltip: 'Import GPX',
                  icon: const Icon(Icons.file_open_outlined),
                  onPressed: () => importGpxRoute(context),
                ),
              ],
            ),
      body: BlocBuilder<GpxRouteCubit, GpxRouteState>(
        builder: (context, state) {
          if (state.routes.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.route, color: Colors.white24, size: 48),
                  const SizedBox(height: 12),
                  const Text(
                    'No routes yet',
                    style: TextStyle(color: Colors.white54, fontSize: 16),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Import a .gpx track or route to follow it on the map',
                    style: TextStyle(color: Colors.white38, fontSize: 13),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: () => importGpxRoute(context),
                    icon: const Icon(Icons.file_open_outlined),
                    label: const Text('Import GPX'),
                  ),
                  if (_session(context) != null) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => _toMap(context, TripMapAction.planRoute),
                      icon: const Icon(Icons.edit_road),
                      label: const Text('Plan a route on the map'),
                    ),
                  ],
                ],
              ),
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: state.routes.length,
            itemBuilder: (context, i) {
              final route = state.routes[i];
              return ShareSelectable(
                controller: selection,
                id: route.id,
                child: _RouteTile(
                  route: route,
                  active: route.id == state.activeRouteId,
                  onTap: () {
                    context.read<GpxRouteCubit>().activate(route.id);
                    Navigator.of(context).pop();
                  },
                ),
              );
            },
          );
        },
      ),
    );
  }
}

TripSessionCubit? _session(BuildContext context) {
  try {
    return context.read<TripSessionCubit>();
  } catch (_) {
    return null;
  }
}

/// Follows [routeId] through the shared Follow Route request, then returns
/// to the map.
void _followRoute(BuildContext context, String routeId) {
  final session = _session(context);
  if (session == null) return;
  session.followRoute(routeId);
  Navigator.of(context).popUntil((r) => r.isFirst);
}

/// Hands [action] to the map (Plan Route / Follow Route) and returns to it.
void _toMap(BuildContext context, TripMapAction action, {String? routeId}) {
  final session = _session(context);
  if (session == null) return;
  session.request(action, routeId: routeId);
  Navigator.of(context).popUntil((r) => r.isFirst);
}

/// Pick a GPX file and import it as the active route. Shows a snackbar for
/// the result. Returns true when a route was imported.
Future<bool> importGpxRoute(BuildContext context) async {
  final cubit = context.read<GpxRouteCubit>();
  final messenger = ScaffoldMessenger.of(context);
  try {
    final picked = await GpxFiles.pick();
    if (picked == null) return false;
    final bundle = GpxParser.parseBundle(
      picked.text,
      fallbackName: picked.fallbackName,
    );
    var first = true;
    final summary = await GpxWaypointImporter.importBundle(
      bundle,
      poiService: PoiService(),
      folderService: WaypointFolderService(),
      saveRoute: (r) async {
        await cubit.saveRoute(r, activate: first);
        first = false;
      },
    );
    AppNotification.showOn(
      messenger,
      AppNotificationKind.success,
      summary.describe(),
    );
    return summary.routesImported > 0 || summary.waypointsImported > 0;
  } on GpxFormatException catch (e) {
    AppNotification.showOn(messenger, AppNotificationKind.error, e.message);
  } catch (e) {
    debugPrint('[GpxImport] $e');
    AppNotification.showOn(
      messenger,
      AppNotificationKind.error,
      'Could not import that file.',
    );
  }
  return false;
}

enum _RouteAction {
  follow,
  show,
  edit,
  share,
  export,
  exportKmz,
  download,
  rename,
  delete,
}

class _RouteTile extends StatelessWidget {
  final GpxRoute route;
  final bool active;
  final VoidCallback onTap;

  const _RouteTile({
    required this.route,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final profile = RouteProfile.fromRoute(route);
    final units = context.units;
    final parts = [
      formatRouteDistance(profile.totalDistanceMeters, units),
      if (profile.hasElevation)
        '↑${formatRouteElevation(profile.elevationGainMeters, units)}',
      if (route.waypoints.isNotEmpty)
        '${route.waypoints.length} waypoint${route.waypoints.length == 1 ? '' : 's'}',
    ];
    return ListTile(
      leading: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: Colors.deepOrangeAccent.withAlpha(40),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(
          active ? Icons.near_me : Icons.route,
          color: Colors.deepOrangeAccent,
        ),
      ),
      title: Text(
        route.name,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w500,
        ),
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${parts.join('  •  ')}${active ? '\nOn the map' : ''}',
        style: const TextStyle(color: Colors.white54, fontSize: 12),
      ),
      isThreeLine: active,
      onTap: onTap,
      trailing: Builder(
        builder: (btnContext) => PopupMenuButton<_RouteAction>(
          icon: const Icon(Icons.more_vert, color: Colors.white54),
          onSelected: (a) => _onAction(btnContext, a),
          itemBuilder: (_) => [
            if (_session(context) != null)
              const PopupMenuItem(
                value: _RouteAction.follow,
                child: Text('Follow route'),
              ),
            const PopupMenuItem(
              value: _RouteAction.show,
              child: Text('Show on map'),
            ),
            const PopupMenuItem(
              value: _RouteAction.edit,
              child: Text('Edit'),
            ),
            const PopupMenuItem(
              value: _RouteAction.share,
              child: Text('Share route file (opens in Atlix)'),
            ),
            const PopupMenuItem(
              value: _RouteAction.export,
              child: Text('Export GPX'),
            ),
            const PopupMenuItem(
              value: _RouteAction.exportKmz,
              child: Text('Export KMZ (Google Earth)'),
            ),
            const PopupMenuItem(
              value: _RouteAction.download,
              child: Text('Download offline map'),
            ),
            const PopupMenuItem(
              value: _RouteAction.rename,
              child: Text('Rename'),
            ),
            const PopupMenuItem(
              value: _RouteAction.delete,
              child: Text('Delete'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _onAction(BuildContext context, _RouteAction action) async {
    final cubit = context.read<GpxRouteCubit>();
    switch (action) {
      case _RouteAction.follow:
        _followRoute(context, route.id);
      case _RouteAction.show:
        onTap();
      case _RouteAction.edit:
        // Show the route on the map with editing turned on.
        final edit = cubit.requestEdit(route.id);
        Navigator.of(context).popUntil((r) => r.isFirst);
        await edit;
      case _RouteAction.share:
        await openShareItems(
          context,
          ShareSelection.of('gpx_routes', [route.id]),
        );
      case _RouteAction.export:
        await GpxFiles.shareRoute(context, route);
      case _RouteAction.exportKmz:
        final bytes = await KmzExport.build(
          name: route.name,
          routes: [KmzExport.route(route)],
        );
        if (context.mounted) {
          await KmzExport.share(context, route.name, bytes);
        }
      case _RouteAction.download:
        await cubit.activate(route.id);
        if (context.mounted) Navigator.of(context).pop();
        await cubit.downloadOffline(route.id);
      case _RouteAction.rename:
        final name = await _askName(context, route.name);
        if (name != null) await cubit.rename(route.id, name);
      case _RouteAction.delete:
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: Colors.grey[850],
            title: const Text(
              'Delete Route?',
              style: TextStyle(color: Colors.white),
            ),
            content: Text(
              'Remove "${route.name}" from Atlix. Offline maps you '
              'downloaded stay in Offline Maps.',
              style: const TextStyle(color: Colors.white70),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text(
                  'Cancel',
                  style: TextStyle(color: Colors.white54),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text(
                  'Delete',
                  style: TextStyle(color: Colors.red),
                ),
              ),
            ],
          ),
        );
        if (ok == true) await cubit.delete(route.id);
    }
  }

  Future<String?> _askName(BuildContext context, String current) {
    final controller = TextEditingController(text: current);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.grey[850],
        title: const Text(
          'Rename Route',
          style: TextStyle(color: Colors.white),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
