// GUI <-> CLI through a real relayd, driven via the real widget tree.
// Run (Linux, needs a display; headless: xvfb-run):
//   xvfb-run -a flutter test integration_test -d linux \
//     --dart-define=RELAYD=$PWD/../server/bin/relayd --dart-define=MBX=/path/mbx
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
const _mbx = String.fromEnvironment('MBX');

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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'create space in GUI, CLI joins, text both ways, file to GUI',
    (tester) async {
      final relay = await RelaydHarness.start(_relayd);
      final tmp = await Directory.systemTemp.createTemp('selfbox-it');
      addTearDown(() async {
        await tmp.delete(recursive: true);
        await relay.stop();
      });
      final home = '${tmp.path}/cli';
      Future<ProcessResult> mbx(List<String> a) async {
        final r = await Process.run(_mbx, ['--home', home, ...a]);
        expect(r.exitCode, 0, reason: '${a.first}: ${r.stderr}');
        return r;
      }

      final engine = SyncEngine(
        db: AppDatabase(NativeDatabase.memory()),
        secrets: FileSecretStore(File('${tmp.path}/secrets.json')),
        dataDir: Directory('${tmp.path}/data'),
        downloadDir: Directory('${tmp.path}/dl'),
        deviceType: 'linux',
      );
      addTearDown(engine.dispose);

      // Phone-sized surface (mobile-first layout).
      tester.view.physicalSize = const Size(420, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(scopeWith(engine, const SelfboxApp()));
      await tester.pumpAndSettle();

      // Onboarding through the UI.
      await tester.tap(find.text('Devices').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('New space'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('relay-url')), relay.url);
      await tester.enterText(
        find.byKey(const Key('bootstrap')),
        relay.bootstrap,
      );
      await tester.enterText(find.byKey(const Key('alias')), 'gui-linux');
      await tester.tap(find.byKey(const Key('create')));
      await pumpUntil(tester, find.byKey(const Key('add-device')));

      // Invite QR renders.
      await tester.tap(find.byKey(const Key('add-device')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('add-invite')));
      await pumpUntil(tester, find.byKey(const Key('invite-qr')));
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // CLI joins with a fresh invite and talks to the app.
      await mbx(['join', await engine.invite(), '--alias', 'cli']);
      await mbx(['send-text', 'hello from CLI']);
      final f = File('${tmp.path}/doc.bin')
        ..writeAsBytesSync(List.generate(200000, (i) => i % 251));
      await mbx(['send-file', f.path]);

      await tester.tap(find.text('Chat').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('thread-all')));
      await pumpUntil(tester, find.text('hello from CLI'));
      await pumpUntil(tester, find.text('doc.bin'));
      await pumpUntil(tester, find.byTooltip('Open'));
      expect(
        Directory('${tmp.path}/dl').listSync().whereType<File>(),
        isNotEmpty,
      );

      await tester.enterText(find.byKey(const Key('composer')), 'hi from GUI');
      await tester.pump();
      // integration_test on a headless Linux surface often misses IconButton
      // hit-tests; invoke the handler directly once the button is enabled.
      final send = tester.widget<IconButton>(find.byKey(const Key('send')));
      expect(send.onPressed, isNotNull, reason: 'composer should enable Send');
      send.onPressed!();
      await tester.pump();
      await pumpUntil(
        tester,
        find.byKey(const Key('st-sent')),
        timeout: const Duration(seconds: 20),
      );
      final r = await mbx(['sync', '--out', '${tmp.path}/cli-in']);
      expect(r.stdout as String, contains('hi from GUI'));
    },
    skip: _relayd.isEmpty || _mbx.isEmpty,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
