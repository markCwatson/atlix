import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../services/pin_directions_math.dart';
import '../../services/trip_plan_link.dart';

/// Bottom sheet to fill in and share a trip plan link.
class TripPlanSheet extends StatefulWidget {
  final double latitude;
  final double longitude;
  final String? initialTitle;
  final String? initialNotes;

  const TripPlanSheet({
    super.key,
    required this.latitude,
    required this.longitude,
    this.initialTitle,
    this.initialNotes,
  });

  static Future<void> show(
    BuildContext context, {
    required double latitude,
    required double longitude,
    String? title,
    String? notes,
  }) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.grey[900],
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => TripPlanSheet(
      latitude: latitude,
      longitude: longitude,
      initialTitle: title,
      initialNotes: notes,
    ),
  );

  /// Text that goes in the share sheet alongside the link.
  static String shareText(TripPlan plan, Uri link, {String? returnLabel}) {
    final b = StringBuffer('Trip plan: ${plan.title ?? 'Atlix trip'}\n');
    b.writeln(
      'Trailhead: ${PinDirectionsMath.formatCoordinates(plan.latitude, plan.longitude)}',
    );
    if (returnLabel != null) b.writeln('Expected back: $returnLabel');
    b.write(link.toString());
    return b.toString();
  }

  @override
  State<TripPlanSheet> createState() => _TripPlanSheetState();
}

class _TripPlanSheetState extends State<TripPlanSheet> {
  late final _title = TextEditingController(text: widget.initialTitle ?? '');
  late final _notes = TextEditingController(text: widget.initialNotes ?? '');
  final _emergency = TextEditingController();
  late DateTime _return = _defaultReturn();

  static DateTime _defaultReturn() {
    final t = DateTime.now().add(const Duration(hours: 8));
    return DateTime(
      t.year,
      t.month,
      t.day,
      t.hour,
      t.minute < 30 ? 30 : 0,
    ).add(Duration(hours: t.minute < 30 ? 0 : 1));
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    _emergency.dispose();
    super.dispose();
  }

  String _returnLabel(BuildContext context) {
    final loc = MaterialLocalizations.of(context);
    final time = loc.formatTimeOfDay(
      TimeOfDay.fromDateTime(_return),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return '${loc.formatMediumDate(_return)}, $time';
  }

  Future<void> _pickReturn() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _return.isBefore(now) ? now : _return,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 30)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_return),
    );
    if (time == null || !mounted) return;
    setState(() {
      _return = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  Future<void> _share(BuildContext buttonContext) async {
    final plan = TripPlan(
      latitude: widget.latitude,
      longitude: widget.longitude,
      title: _title.text,
      expectedReturn: _return,
      notes: _notes.text,
      emergencyNote: _emergency.text,
    );
    final link = TripPlanLink.encode(plan);
    final box = buttonContext.findRenderObject() as RenderBox?;
    final origin = box != null && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    final text = TripPlanSheet.shareText(
      TripPlanLink.decode(link), // what the recipient will actually see
      link,
      returnLabel: _returnLabel(context),
    );
    await SharePlus.instance.share(
      ShareParams(
        text: text,
        subject:
            'Trip plan: ${plan.title?.trim().isNotEmpty == true ? plan.title!.trim() : 'Atlix trip'}',
        sharePositionOrigin: origin,
      ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  InputDecoration _dec(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(color: Colors.white38),
    filled: true,
    isDense: true,
    fillColor: Colors.grey[800],
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide.none,
    ),
  );

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(color: Colors.white);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Share Trip Plan',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Trailhead ${PinDirectionsMath.formatCoordinates(widget.latitude, widget.longitude)}',
                style: const TextStyle(color: Colors.white54, fontSize: 13),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _title,
                style: style,
                maxLength: TripPlanLink.maxTitle,
                decoration: _dec('Trip title'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.schedule, color: Colors.orangeAccent),
                title: const Text('Expected back', style: style),
                subtitle: Text(
                  _returnLabel(context),
                  style: const TextStyle(color: Colors.white70),
                ),
                trailing: const Icon(
                  Icons.edit,
                  color: Colors.white38,
                  size: 18,
                ),
                onTap: _pickReturn,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _notes,
                style: style,
                maxLines: 3,
                maxLength: TripPlanLink.maxNotes,
                decoration: _dec('Route, party, gear (optional)'),
              ),
              TextField(
                controller: _emergency,
                style: style,
                maxLines: 2,
                maxLength: TripPlanLink.maxEmergency,
                decoration: _dec('If I\'m not back… (optional)'),
              ),
              const SizedBox(height: 8),
              Builder(
                builder: (bCtx) => SizedBox(
                  height: 48,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.orangeAccent,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.ios_share),
                    label: const Text('Share'),
                    onPressed: () => _share(bCtx),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
