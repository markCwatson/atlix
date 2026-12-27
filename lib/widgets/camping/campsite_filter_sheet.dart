import 'package:flutter/material.dart';

import '../../models/campsite.dart';

/// Interactive filter sheet for campsites.
class CampsiteFilterSheet extends StatefulWidget {
  final CampsiteFilter initial;
  final ValueChanged<CampsiteFilter> onApply;

  const CampsiteFilterSheet({
    super.key,
    required this.initial,
    required this.onApply,
  });

  @override
  State<CampsiteFilterSheet> createState() => _CampsiteFilterSheetState();
}

class _CampsiteFilterSheetState extends State<CampsiteFilterSheet> {
  late CampsiteFilter _filter;

  @override
  void initState() {
    super.initState();
    _filter = widget.initial;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Campsite Filters',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (_filter.isActive)
                  TextButton(
                    onPressed: () => setState(() => _filter = CampsiteFilter.empty),
                    child: const Text('Reset'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            const Text('Fee', style: TextStyle(color: Colors.white70, fontSize: 13)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('All'),
                  selected: _filter.feeFilter == CampsiteFeeFilter.all,
                  onSelected: (_) => setState(
                    () => _filter = _filter.copyWith(feeFilter: CampsiteFeeFilter.all),
                  ),
                ),
                ChoiceChip(
                  label: const Text('Free'),
                  selected: _filter.feeFilter == CampsiteFeeFilter.freeOnly,
                  onSelected: (_) => setState(
                    () => _filter = _filter.copyWith(feeFilter: CampsiteFeeFilter.freeOnly),
                  ),
                ),
                ChoiceChip(
                  label: const Text('Fee'),
                  selected: _filter.feeFilter == CampsiteFeeFilter.feeOnly,
                  onSelected: (_) => setState(
                    () => _filter = _filter.copyWith(feeFilter: CampsiteFeeFilter.feeOnly),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Text('Site Type', style: TextStyle(color: Colors.white70, fontSize: 13)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('All'),
                  selected: _filter.typeFilter == CampsiteTypeFilter.all,
                  onSelected: (_) => setState(
                    () => _filter = _filter.copyWith(typeFilter: CampsiteTypeFilter.all),
                  ),
                ),
                ChoiceChip(
                  label: const Text('Developed'),
                  selected: _filter.typeFilter == CampsiteTypeFilter.developedOnly,
                  onSelected: (_) => setState(
                    () => _filter = _filter.copyWith(typeFilter: CampsiteTypeFilter.developedOnly),
                  ),
                ),
                ChoiceChip(
                  label: const Text('Primitive / Dispersed'),
                  selected: _filter.typeFilter == CampsiteTypeFilter.primitiveOnly,
                  onSelected: (_) => setState(
                    () => _filter = _filter.copyWith(typeFilter: CampsiteTypeFilter.primitiveOnly),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Text('Amenities', style: TextStyle(color: Colors.white70, fontSize: 13)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                FilterChip(
                  label: const Text('Reservable'),
                  selected: _filter.reservableOnly,
                  onSelected: (v) => setState(
                    () => _filter = _filter.copyWith(reservableOnly: v),
                  ),
                ),
                FilterChip(
                  label: const Text('Tent'),
                  selected: _filter.tentOnly,
                  onSelected: (v) => setState(
                    () => _filter = _filter.copyWith(tentOnly: v),
                  ),
                ),
                FilterChip(
                  label: const Text('RV'),
                  selected: _filter.rvOnly,
                  onSelected: (v) => setState(
                    () => _filter = _filter.copyWith(rvOnly: v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () {
                  widget.onApply(_filter);
                  Navigator.of(context).pop();
                },
                child: const Text('Apply Filters'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
