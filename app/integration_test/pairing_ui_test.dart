// Reverse QR pairing through the real widget tree and a real relayd.
// Run (Linux, needs a display; headless: xvfb-run):
//   xvfb-run -a flutter test integration_test/pairing_ui_test.dart -d linux \
//     --dart-define=RELAYD=$PWD/../server/bin/relayd
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:selfbox/app.dart';
import 'package:selfbox/core/secret_store.dart';
import 'package:selfbox/core/sync_engine.dart';
import 'package:selfbox/data/app_database.dart';

import '../test/support/relayd_harness.dart';
import '../test/support/test_engine.dart' show scopeWith;

const _relayd = String.fromEnvironment('RELAYD');

Future<void> pumpUntil(
  WidgetTester t,
  Finder f, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final end = DateTime.now().add(timeout);
  while (f.evaluate().isEmpty) {
    if (DateTime.now().isAfter(end)) {
      throw TestFailure('timeout waiting for $f');
    }
    await t.pump(const Duration(milliseconds: 100));
  }
}

SyncEngine _engine(Directory tmp, String name, String type) => SyncEngine(
  db: AppDatabase(NativeDatabase.memory()),
  secrets: MemorySecretStore(),
  dataDir: Directory('${tmp.path}/$name/data'),
  downloadDir: Directory('${tmp.path}/$name/dl'),
  deviceType: type,
  longPollWait: 2,
);

String _text(Finder f) {
  final w = f.evaluate().single.widget;
  return w is SelectableText ? w.data! : (w as Text).data!;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<(RelaydHarness, Directory)> setUpRelay() async {
    final relay = await RelaydHarness.start(_relayd);
    final tmp = await Directory.systemTemp.createTemp('selfbox-pairui');
    addTearDown(() async {
      await tmp.delete(recursive: true);
      await relay.stop();
    });
    return (relay, tmp);
  }

  testWidgets(
    'new device (GUI) shows QR; existing device answers; GUI joins itself',
    (tester) async {
      final (relay, tmp) = await setUpRelay();
      final phone = _engine(tmp, 'phone', 'android');
      await phone.createSpace(
        relayUrl: relay.url,
        bootstrapToken: relay.bootstrap,
        alias: 'phone',
      );
      final pc = _engine(tmp, 'pc', 'linux');
      addTearDown(() async {
        await phone.dispose();
        await pc.dispose();
      });
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(scopeWith(pc, const SelfboxApp()));
      await tester.pumpAndSettle();
      // wide layout: the hamburger menu of the sidebar
      await tester.tap(find.byKey(const Key('side-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('menu-devices')));
      await tester.pumpAndSettle();

      // default on a camera-less PC: "Connect by QR"
      await tester.enterText(find.byKey(const Key('pair-relay')), relay.url);
      await tester.enterText(find.byKey(const Key('alias')), 'ubuntu-pc');
      await tester.tap(find.byKey(const Key('pair-start')));
      await pumpUntil(tester, find.byKey(const Key('pair-qr')));
      final code = _text(find.byKey(const Key('pair-code-text')));
      final verification = _text(find.byKey(const Key('pair-verification')));
      expect(code, matches(RegExp(r'^[0-9A-Z]{4}(-[0-9A-Z]{4}){3}$')));

      // the phone side (engine API; the GUI path is the next test)
      final info = await phone.pairLookup(code);
      expect(info.alias, 'ubuntu-pc');
      expect(info.verification, verification);
      await phone.pairApprove(info);

      // the PC GUI switches to the paired view by itself
      await pumpUntil(tester, find.byKey(const Key('add-device')));
      expect(pc.account!.spaceId, phone.account!.spaceId);
      expect(find.byKey(const Key('pair-qr')), findsNothing);
    },
    skip: _relayd.isEmpty,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets(
    'existing device (GUI): Add device -> enter code -> compare -> confirm',
    (tester) async {
      final (relay, tmp) = await setUpRelay();
      final phone = _engine(tmp, 'phone', 'android');
      await phone.createSpace(
        relayUrl: relay.url,
        bootstrapToken: relay.bootstrap,
        alias: 'phone',
      );
      phone.start();
      final pc = _engine(tmp, 'pc', 'linux');
      addTearDown(() async {
        await phone.dispose();
        await pc.dispose();
      });
      tester.view.physicalSize = const Size(420, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // the new device registers a request (a headless engine here)
      final session = await tester.runAsync(
        () => pc.startPairing(relayUrl: relay.url, alias: 'ubuntu-pc'),
      );
      final joined = tester.runAsync(() => pc.awaitPairing(session!));

      await tester.pumpWidget(scopeWith(phone, const SelfboxApp()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Devices').last);
      await pumpUntil(tester, find.byKey(const Key('add-device')));
      await tester.tap(find.byKey(const Key('add-device')));
      await tester.pumpAndSettle();
      // no camera on Linux: scanner entry is hidden, typed code is offered
      expect(find.byKey(const Key('add-scan')), findsNothing);
      await tester.tap(find.byKey(const Key('add-code')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('pair-code-input')),
        session!.code.display.toLowerCase(),
      );
      await tester.tap(find.byKey(const Key('pair-code-go')));
      await pumpUntil(tester, find.byKey(const Key('pair-confirm')));

      // both screens show the same name + code
      expect(_text(find.byKey(const Key('pair-confirm-name'))), 'ubuntu-pc');
      expect(
        _text(find.byKey(const Key('pair-confirm-code'))),
        session.verification,
      );
      await tester.tap(find.byKey(const Key('pair-confirm')));
      await pumpUntil(tester, find.textContaining('ubuntu-pc'));
      await joined;
      expect(pc.account!.spaceId, phone.account!.spaceId);
      // the device list shows the new member (reload: the relay learns of it
      // only once the new device itself has registered)
      await tester.tap(find.byTooltip('Refresh'));
      await pumpUntil(
        tester,
        find.text('ubuntu-pc'),
        timeout: const Duration(seconds: 20),
      );
    },
    skip: _relayd.isEmpty,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
