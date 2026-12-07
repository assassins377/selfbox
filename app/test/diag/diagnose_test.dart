import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:selfbox/app.dart';
import 'package:selfbox/diag/diagnose.dart';
import 'package:selfbox/l10n/app_localizations.dart';
import 'package:selfbox/relay/relay_client.dart';
import 'package:selfbox/ui/pages/diag_page.dart';

import '../support/test_engine.dart';

void phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

DiagInput snap({
  List<IfaceSnap> ifaces = const [],
  int lanPeers = 0,
  bool lanListening = true,
  RelayVerdict relay = RelayVerdict.none,
  int? rttMs,
  String? lastError,
}) {
  return DiagInput(
    ifaces: ifaces,
    lanPeers: lanPeers,
    lanListening: lanListening,
    relay: relay,
    rttMs: rttMs,
    lastError: lastError,
  );
}

IfaceSnap real(String name) =>
    IfaceSnap(name, skipped: false, ips: const ['192.168.1.20']);

IfaceSnap tunnel(String name) =>
    IfaceSnap(name, skipped: true, ips: const ['10.8.0.2']);

DiagLine line(DiagInput input, DiagCode code) =>
    diagnose(input).singleWhere((l) => l.code == code);

void main() {
  test('no interfaces means no network and no LAN', () {
    final lines = diagnose(snap());
    expect(lines.map((l) => l.code), [
      DiagCode.netOffline,
      DiagCode.lanOffline,
      DiagCode.relayNone,
    ]);
    expect(lines.every((l) => l.level != DiagLevel.ok), isTrue);
    expect(line(snap(), DiagCode.netOffline).level, DiagLevel.bad);
  });

  test('only a tunnel is a VPN that hides the LAN', () {
    final input = snap(ifaces: [tunnel('wg0')]);
    expect(line(input, DiagCode.netVpn).level, DiagLevel.warn);
    expect(line(input, DiagCode.netVpn).extra, contains('wg0 (vpn)'));
    expect(line(input, DiagCode.lanVpn).level, DiagLevel.bad);
  });

  test('a real interface with nobody nearby stays quiet', () {
    final input = snap(ifaces: [real('wlan0')]);
    expect(line(input, DiagCode.netUp).extra, 'wlan0');
    expect(line(input, DiagCode.lanQuiet).level, DiagLevel.warn);
  });

  test('a VirtualBox host nic next to Wi-Fi is not the LAN', () {
    final input = snap(
      ifaces: [
        real('Wi-Fi'),
        const IfaceSnap('Ethernet 3', skipped: true, ips: ['192.168.56.1']),
      ],
    );
    expect(line(input, DiagCode.netUp).extra, contains('Wi-Fi'));
    expect(line(input, DiagCode.netUp).extra, contains('Ethernet 3 (vpn)'));
    expect(line(input, DiagCode.lanQuiet).level, DiagLevel.warn);
  });

  test('visible peers are counted', () {
    final peers = line(
      snap(ifaces: [real('wlan0')], lanPeers: 2),
      DiagCode.lanPeers,
    );
    expect(peers.level, DiagLevel.ok);
    expect(peers.n, 2);
  });

  test('a real interface that is not listening is a LAN start failure', () {
    final input = snap(ifaces: [real('wlan0')], lanListening: false);
    expect(line(input, DiagCode.lanDown).level, DiagLevel.warn);
  });

  test('relay failures are classified without a second lookup', () {
    expect(
      verdictOfRelay(const SocketException('Failed host lookup: relay')),
      RelayVerdict.dns,
    );
    expect(
      verdictOfRelay(const SocketException('Network is unreachable')),
      RelayVerdict.offline,
    );
    expect(verdictOfRelay(TimeoutException('slow')), RelayVerdict.down);
    expect(verdictOfRelay(HandshakeException('tls')), RelayVerdict.down);
    expect(
      verdictOfRelay(RelayException(401, 'unauthorized', 'no')),
      RelayVerdict.unauthorized,
    );
    expect(
      verdictOfRelay(RelayException(403, 'device_revoked', 'gone')),
      RelayVerdict.revoked,
    );
    expect(
      verdictOfRelay(RelayException(403, 'forbidden', 'no')),
      RelayVerdict.unauthorized,
    );
    expect(
      verdictOfRelay(RelayException(429, 'rate_limited', 'slow down')),
      RelayVerdict.limited,
    );
    expect(
      verdictOfRelay(RelayException(500, 'internal', 'boom')),
      RelayVerdict.down,
    );
  });

  test('a successful relay round trip keeps the measured time', () {
    final ok = line(
      snap(ifaces: [real('wlan0')], relay: RelayVerdict.ok, rttMs: 37),
      DiagCode.relayOk,
    );
    expect(ok.level, DiagLevel.ok);
    expect(ok.n, 37);
  });

  test('relay verdicts keep their severity', () {
    expect(
      line(snap(relay: RelayVerdict.offline), DiagCode.relayOffline).level,
      DiagLevel.bad,
    );
    expect(
      line(snap(relay: RelayVerdict.dns), DiagCode.relayDns).level,
      DiagLevel.bad,
    );
    expect(
      line(snap(relay: RelayVerdict.limited), DiagCode.relayLimited).level,
      DiagLevel.warn,
    );
    expect(
      line(snap(relay: RelayVerdict.revoked), DiagCode.relayRevoked).level,
      DiagLevel.bad,
    );
  });

  test('a trimmed last error is an extra warning', () {
    final err = line(snap(lastError: '  timeout  '), DiagCode.lastError);
    expect(err.level, DiagLevel.warn);
    expect(err.extra, 'timeout');
    expect(
      diagnose(snap(lastError: '   ')).map((l) => l.code),
      isNot(contains(DiagCode.lastError)),
    );
  });

  testWidgets('settings opens diagnostics', (tester) async {
    phone(tester);
    await tester.pumpWidget(scopeWith(testEngine(), const SelfboxApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('open-diag')),
      200,
      scrollable: find.descendant(
        of: find.byKey(const Key('settings-list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byKey(const Key('open-diag')));
    await tester.pump();
    await tester.pump();
    // The live probe lists interfaces on the real event loop.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('diag-run')), findsOneWidget);
    expect(find.text('Relay is not set up'), findsOneWidget);
  });

  testWidgets('the page shows the classified lines', (tester) async {
    phone(tester);
    await tester.pumpWidget(
      scopeWith(
        testEngine(),
        MaterialApp(
          localizationsDelegates: [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: DiagPage(
            probe: (_) async => const [
              DiagLine(DiagCode.lanVpn, DiagLevel.bad),
              DiagLine(DiagCode.relayOk, DiagLevel.ok, n: 12),
              DiagLine(DiagCode.lastError, DiagLevel.warn, extra: 'timeout'),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('192.168.0.0/16'), findsOneWidget);
    expect(find.textContaining('10.0.0.0/8'), findsOneWidget);
    expect(find.text('Relay answered, 12 ms'), findsOneWidget);
    expect(find.text('Last error: timeout'), findsOneWidget);
    expect(find.byKey(const Key('diag-run')), findsOneWidget);
  });
}
