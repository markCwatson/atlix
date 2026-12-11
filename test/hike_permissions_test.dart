import 'package:flutter_test/flutter_test.dart';
import 'package:atlix/services/hike_permissions.dart';

class _FakeGateway implements HikePermissionGateway {
  _FakeGateway({
    this.notif = false,
    this.fg = false,
    this.bg = false,
    this.grantNotif = true,
    this.grantFg = true,
    this.grantBg = true,
  });

  bool notif, fg, bg;
  final bool grantNotif, grantFg, grantBg;
  final calls = <String>[];

  @override
  Future<bool> notificationsGranted() async => notif;
  @override
  Future<bool> requestNotifications() async {
    calls.add('notif');
    return notif = grantNotif;
  }

  @override
  Future<bool> foregroundLocationGranted() async => fg;
  @override
  Future<bool> requestForegroundLocation() async {
    calls.add('fg');
    return fg = grantFg;
  }

  @override
  Future<bool> backgroundLocationGranted() async => bg;
  @override
  Future<bool> requestBackgroundLocation() async {
    calls.add('bg');
    return bg = grantBg;
  }
}

void main() {
  test('asks notifications, foreground, disclosure, then background', () async {
    final g = _FakeGateway();
    final order = <String>[];
    final flow = AndroidHikePermissionFlow(
      gateway: g,
      showDisclosure: () async {
        order.add('disclosure:${g.calls.join(",")}');
        return true;
      },
    );
    expect(await flow.run(), isTrue);
    expect(g.calls, ['notif', 'fg', 'bg']);
    // The disclosure appears after foreground location, before background.
    expect(order, ['disclosure:notif,fg']);
  });

  test('declining the disclosure never requests background location', () async {
    final g = _FakeGateway();
    final flow = AndroidHikePermissionFlow(
      gateway: g,
      showDisclosure: () async => false,
    );
    expect(await flow.run(), isFalse);
    expect(g.calls, ['notif', 'fg']);
  });

  test('foreground denied stops before disclosure and background', () async {
    final g = _FakeGateway(grantFg: false);
    var shown = false;
    final flow = AndroidHikePermissionFlow(
      gateway: g,
      showDisclosure: () async => shown = true,
    );
    expect(await flow.run(), isFalse);
    expect(shown, isFalse);
    expect(g.calls, ['notif', 'fg']);
  });

  test('already granted permissions are not re-requested', () async {
    final g = _FakeGateway(notif: true, fg: true, bg: true);
    var shown = false;
    final flow = AndroidHikePermissionFlow(
      gateway: g,
      showDisclosure: () async => shown = true,
    );
    expect(await flow.run(), isTrue);
    expect(g.calls, isEmpty);
    expect(shown, isFalse);
  });

  test(
    'denied notifications and background still let foreground proceed',
    () async {
      final g = _FakeGateway(grantNotif: false, grantBg: false);
      final flow = AndroidHikePermissionFlow(
        gateway: g,
        showDisclosure: () async => true,
      );
      expect(await flow.run(), isFalse);
      expect(g.calls, ['notif', 'fg', 'bg']);
      expect(g.fg, isTrue);
    },
  );

  test('disclosure wording mirrors the iOS location description', () {
    expect(
      kBackgroundLocationDisclosureBody,
      contains('record your hiking path'),
    );
    expect(kBackgroundLocationDisclosureBody, contains('background'));
  });
}
