import 'package:flutter/material.dart';

import '../../models/campsite.dart';

/// Bottom sheet to download campsites for the current map area and manage
/// already-downloaded offline areas.
class OfflineCampingAreasSheet extends StatefulWidget {
  final List<OfflineCampingArea> areas;
  final Future<int> Function(String areaName) onDownloadCurrentArea;
  final Future<void> Function(String areaId) onDeleteArea;
  final ValueChanged<OfflineCampingArea>? onZoomToArea;

  const OfflineCampingAreasSheet({
    super.key,
    required this.areas,
    required this.onDownloadCurrentArea,
    required this.onDeleteArea,
    this.onZoomToArea,
  });

  @override
  State<OfflineCampingAreasSheet> createState() =>
      _OfflineCampingAreasSheetState();
}

class _OfflineCampingAreasSheetState extends State<OfflineCampingAreasSheet> {
  late List<OfflineCampingArea> _areas;
  final _nameController = TextEditingController();
  bool _downloading = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    _areas = List.of(widget.areas);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _download() async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _status = null;
    });
    try {
      final label = _nameController.text.trim().isEmpty
          ? 'Map Area ${DateTime.now().month}/${DateTime.now().day}'
          : _nameController.text.trim();
      final count = await widget.onDownloadCurrentArea(label);
      if (!mounted) return;
      _nameController.clear();
      setState(() {
        _status = 'Saved $count campsites for offline use.';
      });
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Download failed: $e');
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          20 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Offline Campsite Areas',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Download all Parks Canada, Recreation.gov, BLM, and USFS campsites in the current map view.',
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _nameController,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      hintText: 'Area name (e.g. Banff, Moab)',
                      hintStyle: TextStyle(color: Colors.white38),
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  key: const Key('download-camping-area-btn'),
                  onPressed: _downloading ? null : _download,
                  icon: _downloading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download, size: 18),
                  label: Text(_downloading ? 'Saving...' : 'Download'),
                ),
              ],
            ),
            if (_status != null) ...[
              const SizedBox(height: 8),
              Text(_status!, style: const TextStyle(color: Colors.amberAccent, fontSize: 12)),
            ],
            const SizedBox(height: 16),
            Text(
              'Downloaded Areas (${_areas.length})',
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            if (_areas.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'No offline areas downloaded yet.',
                  style: TextStyle(color: Colors.white38, fontSize: 13),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _areas.length,
                  separatorBuilder: (_, _) => const Divider(color: Colors.white12, height: 1),
                  itemBuilder: (context, i) {
                    final a = _areas[i];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(a.name, style: const TextStyle(color: Colors.white)),
                      subtitle: Text(
                        '${a.siteCount} sites • ${a.downloadedAt.month}/${a.downloadedAt.day}/${a.downloadedAt.year}',
                        style: const TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                      onTap: widget.onZoomToArea == null
                          ? null
                          : () {
                              Navigator.of(context).pop();
                              widget.onZoomToArea!(a);
                            },
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                        onPressed: () async {
                          await widget.onDeleteArea(a.id);
                          if (!mounted) return;
                          setState(() => _areas.removeWhere((x) => x.id == a.id));
                        },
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
