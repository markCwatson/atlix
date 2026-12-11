import 'package:flutter/material.dart';

import '../models/calibration_record.dart';
import '../models/shotgun_setup.dart';
import '../services/shotgun_service.dart';

/// Loads [setup]'s own calibration (keyed by its profile id) and rebuilds
/// whenever any calibration is saved/deleted or the profile changes.
class CalibratedSigmaBuilder extends StatefulWidget {
  final ShotgunSetup setup;
  final ShotgunService? service;
  final Widget Function(BuildContext context, CalibrationRecord? record)
  builder;

  const CalibratedSigmaBuilder({
    super.key,
    required this.setup,
    required this.builder,
    this.service,
  });

  @override
  State<CalibratedSigmaBuilder> createState() => _CalibratedSigmaBuilderState();
}

class _CalibratedSigmaBuilderState extends State<CalibratedSigmaBuilder> {
  CalibrationRecord? _record;
  String? _loadedFor;
  int _token = 0;

  ShotgunService get _service => widget.service ?? ShotgunService();

  @override
  void initState() {
    super.initState();
    ShotgunService.revision.addListener(_reload);
    _reload();
  }

  @override
  void didUpdateWidget(covariant CalibratedSigmaBuilder old) {
    super.didUpdateWidget(old);
    if (old.setup != widget.setup) _reload();
  }

  @override
  void dispose() {
    ShotgunService.revision.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final token = ++_token;
    final setup = widget.setup;
    if (_loadedFor != setup.id) {
      // Never show another profile's calibration while loading.
      _record = null;
    }
    CalibrationRecord? rec;
    try {
      rec = await _service.loadCalibrationFor(setup);
    } catch (_) {
      rec = null;
    }
    if (!mounted || token != _token) return;
    setState(() {
      _record = (rec != null && rec.setupId == setup.id) ? rec : null;
      _loadedFor = setup.id;
    });
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _loadedFor == widget.setup.id ? _record : null);
}
