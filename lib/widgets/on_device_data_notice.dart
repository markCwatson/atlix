import 'package:flutter/material.dart';
import 'package:hive/hive.dart';

/// Per-installation acknowledgement of the on-device data notice.
/// Deliberately excluded from backups; restoring a backup keeps the local value.
class OnDeviceDataNotice {
  OnDeviceDataNotice._();

  static const acknowledgementKey = 'on_device_data_notice_acknowledged_v1';

  /// Changes when the user agrees, so deferred incoming backups can open.
  static final ValueNotifier<int> acknowledgements = ValueNotifier<int>(0);

  static bool get isAcknowledged {
    if (!Hive.isBoxOpen('settings')) return false;
    return Hive.box('settings').get(acknowledgementKey) == true;
  }

  static Future<void> prepare() async {
    try {
      await Hive.openBox('settings');
    } catch (e) {
      debugPrint('[OnDeviceDataNotice] could not open settings: $e');
    }
  }

  static Future<void> acknowledge() async {
    final box = await Hive.openBox('settings');
    await box.put(acknowledgementKey, true);
    await box.flush();
    acknowledgements.value++;
  }
}

/// Shows the notice before mounting the app's home screen, so location
/// permissions and other prompts wait until the user has agreed.
class OnDeviceDataGate extends StatefulWidget {
  final Widget child;
  const OnDeviceDataGate({super.key, required this.child});

  @override
  State<OnDeviceDataGate> createState() => _OnDeviceDataGateState();
}

class _OnDeviceDataGateState extends State<OnDeviceDataGate> {
  late bool _acknowledged = OnDeviceDataNotice.isAcknowledged;
  bool _saving = false;
  String? _error;

  Future<void> _agree() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await OnDeviceDataNotice.acknowledge();
      if (mounted) setState(() => _acknowledged = true);
    } catch (e) {
      debugPrint('[OnDeviceDataNotice] could not save acknowledgement: $e');
      if (mounted) {
        setState(() {
          _saving = false;
          _error = "Couldn't save your choice. Please try again.";
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_acknowledged) return widget.child;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Material(
                  key: const Key('on-device-notice-card'),
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(20),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Flexible(
                        child: SingleChildScrollView(
                          padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
                          child: OnDeviceDataNoticeContent(),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_error != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(
                                  _error!,
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                              ),
                            FilledButton(
                              key: const Key('on-device-notice-agree'),
                              onPressed: _saving ? null : _agree,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(48),
                              ),
                              child: const Text('I understand'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Reopens the same notice from Settings. Read-only: never changes the
/// saved acknowledgement.
Future<void> showOnDeviceDataNotice(BuildContext context) => showDialog<void>(
  context: context,
  barrierDismissible: true,
  builder: (ctx) => Dialog(
    key: const Key('on-device-notice-review'),
    insetPadding: const EdgeInsets.all(16),
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: OnDeviceDataNoticeContent(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: FilledButton(
              key: const Key('on-device-notice-close'),
              onPressed: () => Navigator.of(ctx).pop(),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              child: const Text('Close'),
            ),
          ),
        ],
      ),
    ),
  ),
);

/// The notice text, shared by the first-launch card and Settings.
class OnDeviceDataNoticeContent extends StatelessWidget {
  const OnDeviceDataNoticeContent({super.key});

  static const _bold = TextStyle(fontWeight: FontWeight.w700);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = theme.textTheme.bodyMedium!.copyWith(
      fontSize: 14.5,
      height: 1.28,
      color: theme.colorScheme.onSurface,
    );

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 3),
      child: Text(
        text,
        style: body.copyWith(
          fontWeight: FontWeight.w700,
          color: theme.colorScheme.primary,
        ),
      ),
    );

    TextSpan t(String s) => TextSpan(text: s);
    TextSpan b(String s) => TextSpan(text: s, style: _bold);

    return DefaultTextStyle(
      style: body,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.phonelink_lock, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Your data stays on this device',
                  style: theme.textTheme.titleLarge!.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Atlix stores all your saved data only on this device. There is no '
            'account or cloud storage, and we do not keep a copy of your data.',
          ),
          heading('Why back up?'),
          const Text(
            'If you delete the app, lose or reset your phone, or switch to a '
            'new phone, your saved data will be lost unless you exported a backup. '
            'Export one regularly and before changing phones.',
          ),
          heading('To save a backup or move to another device'),
          Text.rich(
            TextSpan(
              children: [
                t('On the map, tap the map icon '),
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Icon(
                    Icons.map_outlined,
                    size: 18,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                t(' at the bottom right ('),
                b('Map Controls'),
                t(') → '),
                b('Settings'),
                t('. Scroll down to '),
                b('BACKUP & RESTORE'),
                t(' → '),
                b('Export backup'),
                t('. Optionally set a '),
                b('Passphrase'),
                t(' (10+ characters), then tap '),
                b('Create and share backup'),
                t(
                  '. Save the file outside Atlix or send it to your other '
                  'device. If you set a passphrase, keep it safe; we cannot '
                  'recover it.',
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text.rich(
            TextSpan(
              children: [
                t(
                  'Your photos are included in the backup file by default. '
                  'Leave ',
                ),
                b('Include photos'),
                t(' on to keep them.'),
              ],
            ),
          ),
          heading('To restore on a new or reinstalled device'),
          Text.rich(
            TextSpan(
              children: [
                t('Go to '),
                b('Map Controls'),
                t(' → '),
                b('Settings'),
                t(' → '),
                b('BACKUP & RESTORE'),
                t(' → '),
                b('Import backup'),
                t(
                  '. Choose your .atlix file. If it has a passphrase, enter '
                  'it and tap ',
                ),
                b('Unlock'),
                t('. Then tap '),
                b('Merge with this phone'),
                t(' or '),
                b('Replace all'),
                t('.'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'You can read this again anytime under BACKUP & RESTORE in Settings.',
            style: body.copyWith(
              fontSize: 13,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
