import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:selfbox/app.dart';
import 'package:selfbox/core/sync_engine.dart';
import 'package:selfbox/crypto/mbx_crypto.dart';
import 'package:selfbox/data/app_database.dart';

import 'support/test_engine.dart';

void phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

const _self = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _peer = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

Future<SyncEngine> pairedEngine(WidgetTester tester) async {
  final e = testEngine();
  await tester.runAsync(() async {
    e.account = Account(
      relayUrl: 'https://relay.example.org/mbx/v1',
      spaceId: 'cccccccccccccccccccccccccccccccc',
      kSpace: randomBytes(32),
      deviceSeed: randomBytes(32),
      deviceId: _self,
      alias: 'phone',
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    await e.db
        .into(e.db.peers)
        .insert(
          PeersCompanion.insert(deviceId: _peer, alias: const Value('laptop')),
        );
    await e.db.batch((b) {
      b.insertAll(e.db.chatItems, [
        ChatItemsCompanion.insert(
          id: '0190a000-0000-7000-8000-000000000001',
          direction: 'in',
          senderId: _peer,
          kind: 'text',
          body: const Value('hello from laptop'),
          state: ItemState.received,
          createdAt: now - 3000,
        ),
        ChatItemsCompanion.insert(
          id: '0190a000-0000-7000-8000-000000000002',
          direction: 'in',
          senderId: _peer,
          kind: 'video',
          fileName: const Value('movie.mp4'),
          size: const Value(300 << 20),
          manifest: const Value('{}'),
          state: ItemState.remote,
          createdAt: now - 2000,
        ),
        ChatItemsCompanion.insert(
          id: '0190a000-0000-7000-8000-000000000003',
          direction: 'out',
          senderId: _self,
          kind: 'file',
          fileName: const Value('report.pdf'),
          size: const Value(5 << 20),
          state: ItemState.uploading,
          progress: const Value(0.4),
          createdAt: now - 1000,
        ),
        ChatItemsCompanion.insert(
          id: '0190a000-0000-7000-8000-000000000004',
          direction: 'out',
          senderId: _self,
          kind: 'text',
          body: const Value('already sent'),
          state: ItemState.sent,
          createdAt: now - 4000,
        ),
      ]);
    });
  });
  return e;
}

void main() {
  testWidgets('shell shows Chat and navigates to Settings', (tester) async {
    phone(tester);
    await tester.pumpWidget(scopeWith(testEngine(), const SelfboxApp()));
    await tester.pumpAndSettle();
    // Default test locale is en-US.
    expect(find.text('All devices'), findsWidgets);
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('theme-dropdown')), findsOneWidget);
    await tester.tap(find.text('Devices').last);
    await tester.pumpAndSettle();
    expect(find.text('Set up selfbox'), findsOneWidget);
  });

  testWidgets('Russian locale', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('ru')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(scopeWith(testEngine(), const SelfboxApp()));
    await tester.pumpAndSettle();
    expect(find.text('Все устройства'), findsWidgets);
  });

  testWidgets('phone layout: bottom bar and thread push', (tester) async {
    phone(tester);
    await tester.pumpWidget(scopeWith(testEngine(), const SelfboxApp()));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.tap(find.byKey(const Key('thread-all')));
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget);
    // not set up: composer disabled, setup button leads to Devices
    expect(
      tester.widget<IconButton>(find.byKey(const Key('attach'))).onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('go-setup')));
    await tester.pumpAndSettle();
    // no camera on this platform: the reverse QR flow is the default
    expect(find.byKey(const Key('pair-start')), findsOneWidget);
    await tester.tap(find.text('Link'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('link')), findsOneWidget);
  });

  testWidgets('onboarding: Connect by QR validates the relay URL', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(scopeWith(testEngine(), const SelfboxApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Devices').last);
    await tester.pumpAndSettle();
    expect(find.text('Connect by QR'), findsOneWidget);
    expect(find.byKey(const Key('pair-relay')), findsOneWidget);
    expect(find.byKey(const Key('alias')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('pair-relay')), 'not a url');
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('pair-start')));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('onboarding-error')), findsOneWidget);
    expect(find.byKey(const Key('pair-qr')), findsNothing);
  });

  testWidgets('onboarding: bad link shows an error, create form', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(scopeWith(testEngine(), const SelfboxApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Devices').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Link'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('link')), 'https://nope');
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('join')));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('onboarding-error')), findsOneWidget);
    await tester.tap(find.text('New space'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('relay-url')), findsOneWidget);
    expect(find.byKey(const Key('bootstrap')), findsOneWidget);
  });

  testWidgets('feed: bubbles, statuses, progress, send queues', (tester) async {
    phone(tester);
    final e = await pairedEngine(tester);
    await tester.pumpWidget(scopeWith(e, const SelfboxApp()));
    await tester.pumpAndSettle();
    expect(find.text('📎 report.pdf'), findsOneWidget); // thread preview
    await tester.tap(find.byKey(const Key('thread-all')));
    await tester.pumpAndSettle();
    expect(find.text('hello from laptop'), findsOneWidget);
    expect(find.text('laptop'), findsWidgets); // sender alias
    expect(find.text('already sent'), findsOneWidget);
    expect(find.byKey(const Key('st-sent')), findsOneWidget);
    expect(
      tester.widget<Icon>(find.byKey(const Key('st-sent'))).icon,
      Icons.done,
    );
    expect(find.text('movie.mp4'), findsOneWidget);
    expect(find.textContaining('tap to download'), findsOneWidget);
    expect(
      find.byKey(const Key('dl-0190a000-0000-7000-8000-000000000002')),
      findsOneWidget,
    );
    expect(find.textContaining('40%'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await tester.enterText(find.byKey(const Key('composer')), 'ping');
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('send')));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.text('ping'), findsOneWidget);
    expect(find.byKey(const Key('st-queued')), findsOneWidget);
    final pending = await tester.runAsync(() => e.db.nextOutbox(1 << 62));
    expect(pending, isNotNull);
  });

  testWidgets('wide layout: rail + feed side by side', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final e = await pairedEngine(tester);
    await tester.pumpWidget(scopeWith(e, const SelfboxApp()));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byKey(const Key('search')), findsOneWidget);
    expect(find.byKey(const Key('thread-all')), findsOneWidget);
    expect(find.text('hello from laptop'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget); // day separator
    // hamburger menu leads to Settings and back
    await tester.tap(find.byKey(const Key('side-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu-settings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('theme-dropdown')), findsOneWidget);
    expect(find.byKey(const Key('thread-all')), findsOneWidget);
  });

  testWidgets('LAN manual address is shown from the engine', (tester) async {
    phone(tester);
    final e = await pairedEngine(tester);
    e.lanManual = '192.168.1.20';
    await tester.pumpWidget(scopeWith(e, const SelfboxApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byKey(const Key('lan-manual')));
    expect(field.controller!.text, '192.168.1.20');
  });

  testWidgets('wide layout: search filters the message list', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final e = await pairedEngine(tester);
    await tester.pumpWidget(scopeWith(e, const SelfboxApp()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('search')), 'movie');
    await tester.pumpAndSettle();
    expect(find.text('movie.mp4'), findsWidgets);
    await tester.enterText(find.byKey(const Key('search')), 'zzzzqq');
    await tester.pumpAndSettle();
    expect(find.text('Nothing found'), findsOneWidget);
  });
}
