import 'package:flutter/material.dart';

import '../services/ai_waypoint_service.dart';

/// App-bar action that saves an AI identification as a map waypoint.
///
/// Shows a spinner while saving and a check once saved, and ignores taps
/// in both states so one result can't create duplicate pins.
class DropPinButton extends StatefulWidget {
  final Future<AiPinResult> Function() onDrop;

  const DropPinButton({super.key, required this.onDrop});

  @override
  State<DropPinButton> createState() => _DropPinButtonState();
}

class _DropPinButtonState extends State<DropPinButton> {
  bool _busy = false;
  bool _done = false;

  Future<void> _drop() async {
    if (_busy || _done) return;
    setState(() => _busy = true);
    final result = await widget.onDrop();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _done = result.ok;
    });
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(_message(result)),
        backgroundColor: result.ok ? Colors.green : Colors.red[700],
      ),
    );
  }

  static String _message(AiPinResult result) {
    final poi = result.poi;
    if (poi != null) return 'Waypoint "${poi.displayName}" added to map';
    return switch (result.failure!) {
      AiPinFailure.nothingIdentified => 'Nothing identified to pin',
      AiPinFailure.noLocation =>
        'No location for this sighting. Open the map and try again.',
      AiPinFailure.saveFailed => 'Could not save the waypoint',
    };
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: const ValueKey('drop-pin'),
      tooltip: _done ? 'Saved as waypoint' : 'Drop pin on map',
      onPressed: (_busy || _done) ? null : _drop,
      icon: _busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
          : Icon(
              _done ? Icons.where_to_vote : Icons.add_location_alt,
              color: _done ? Colors.greenAccent : Colors.white,
            ),
    );
  }
}
