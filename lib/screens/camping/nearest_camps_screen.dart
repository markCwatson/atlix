import 'package:flutter/material.dart';

import '../../models/campsite.dart';
import '../../services/camping/camping_storage_service.dart';
import '../../services/units.dart';
import '../../widgets/camping/campsite_info_sheet.dart';

/// Offline-capable list of nearest campsites sorted by distance from the
/// user's location (or current map center).
class NearestCampsScreen extends StatefulWidget {
  final double fromLat;
  final double fromLon;
  final List<Campsite> sites;
  final CampsiteFilter filter;
  final Units units;
  final ValueChanged<Campsite>? onShowOnMap;
  final ValueChanged<Campsite>? onDirections;
  final ValueChanged<Campsite>? onAddToTrip;

  const NearestCampsScreen({
    super.key,
    required this.fromLat,
    required this.fromLon,
    required this.sites,
    this.filter = CampsiteFilter.empty,
    this.units = Units.imperial,
    this.onShowOnMap,
    this.onDirections,
    this.onAddToTrip,
  });

  @override
  State<NearestCampsScreen> createState() => _NearestCampsScreenState();
}

class _NearestCampsScreenState extends State<NearestCampsScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final filtered = widget.sites.where((s) {
      if (!widget.filter.matches(s)) return false;
      if (_query.isNotEmpty &&
          !s.name.toLowerCase().contains(_query.toLowerCase()) &&
          !s.agency.toLowerCase().contains(_query.toLowerCase())) {
        return false;
      }
      return true;
    });
    final sorted = sortCampsitesByDistance(
      filtered,
      fromLat: widget.fromLat,
      fromLon: widget.fromLon,
    );
    final shown = sorted.take(100).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Nearest Camps'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search campsites or agency...',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _query = v.trim()),
            ),
          ),
          if (widget.filter.isActive)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  const Icon(Icons.tune, size: 14, color: Colors.amberAccent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Filter: ${widget.filter.summary()}',
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: shown.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'No campsites match. Download an area for offline access or adjust your filters.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white54),
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: shown.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final entry = shown[i];
                      final s = entry.site;
                      return ListTile(
                        leading: Icon(
                          s.isMyCamp
                              ? Icons.push_pin
                              : (s.type == CampsiteType.primitiveDispersed
                                    ? Icons.forest
                                    : Icons.cabin),
                          color: s.isMyCamp
                              ? Colors.cyanAccent
                              : (s.type == CampsiteType.primitiveDispersed
                                    ? Colors.amberAccent
                                    : Colors.greenAccent),
                        ),
                        title: Text(s.name),
                        subtitle: Text(
                          '${s.agency} • ${s.type.shortLabel} • ${s.fee.label}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: Text(
                          widget.units.distance(entry.distanceMeters),
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: Colors.white70,
                          ),
                        ),
                        onTap: () {
                          showModalBottomSheet<void>(
                            context: context,
                            isScrollControlled: true,
                            backgroundColor: Colors.grey[900],
                            shape: const RoundedRectangleBorder(
                              borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                            ),
                            builder: (_) => CampsiteInfoSheet(
                              site: s,
                              units: widget.units,
                              distanceMeters: entry.distanceMeters,
                              onDirections: widget.onDirections == null
                                  ? null
                                  : () {
                                      Navigator.of(context).pop();
                                      widget.onDirections!(s);
                                    },
                              onAddToTrip: widget.onAddToTrip == null
                                  ? null
                                  : () => widget.onAddToTrip!(s),
                            ),
                          );
                        },
                        onLongPress: widget.onShowOnMap == null
                            ? null
                            : () {
                                Navigator.of(context).pop();
                                widget.onShowOnMap!(s);
                              },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
