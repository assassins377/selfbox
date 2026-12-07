/// Collects the live snapshot the diagnostic screen classifies.
library;

import 'dart:io';

import '../core/sync_engine.dart';
import '../lan/lan_route.dart';
import 'diagnose.dart';

Future<List<IfaceSnap>> readIfaces() async {
  final list = await NetworkInterface.list(
    includeLinkLocal: false,
    type: InternetAddressType.IPv4,
  );
  final snaps = <IfaceSnap>[];
  for (final iface in list) {
    final ips = [
      for (final a in iface.addresses)
        if (!a.isLoopback && a.type == InternetAddressType.IPv4) a.address,
    ];
    if (ips.isEmpty) continue;
    snaps.add(
      IfaceSnap(
        iface.name,
        skipped: lanIfaceSkipped(iface.name, ips),
        ips: ips,
      ),
    );
  }
  return snaps;
}

Future<List<DiagLine>> runDiag(SyncEngine engine) async {
  final ifaces = await readIfaces();
  var relay = RelayVerdict.none;
  int? rttMs;
  if (engine.account != null) {
    final sw = Stopwatch()..start();
    try {
      await engine.touchRelay();
      rttMs = sw.elapsedMilliseconds;
      relay = RelayVerdict.ok;
    } on Object catch (e) {
      relay = verdictOfRelay(e);
    }
  }
  return diagnose(
    DiagInput(
      ifaces: ifaces,
      lanPeers: engine.lanNow.length,
      lanListening: engine.lanListening,
      relay: relay,
      rttMs: rttMs,
      lastError: engine.status.error,
    ),
  );
}
