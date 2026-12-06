/// Turns a snapshot of interfaces and one relay round-trip into the
/// diagnostic lines. No sockets here, so the cases can be tested directly.
library;

import 'dart:async';
import 'dart:io';

import '../relay/relay_client.dart';

enum DiagLevel { ok, warn, bad }

enum DiagCode {
  netOffline,
  netVpn,
  netUp,
  lanOffline,
  lanVpn,
  lanQuiet,
  lanPeers,
  lanDown,
  relayNone,
  relayOk,
  relayOffline,
  relayDns,
  relayDown,
  relayUnauthorized,
  relayRevoked,
  relayLimited,
  lastError,
}

enum RelayVerdict {
  none,
  ok,
  offline,
  dns,
  down,
  unauthorized,
  revoked,
  limited,
}

class IfaceSnap {
  const IfaceSnap(this.name, {required this.skipped, this.ips = const []});

  final String name;

  /// Tunnel or virtual interface. Multicast on it does not reach the LAN.
  final bool skipped;
  final List<String> ips;
}

class DiagLine {
  const DiagLine(this.code, this.level, {this.n, this.extra});

  final DiagCode code;
  final DiagLevel level;

  /// Peer count or relay round-trip, in milliseconds.
  final int? n;

  /// Interface list or the last engine error. Not a secret.
  final String? extra;
}

class DiagInput {
  const DiagInput({
    required this.ifaces,
    required this.lanPeers,
    required this.lanListening,
    required this.relay,
    this.rttMs,
    this.lastError,
  });

  final List<IfaceSnap> ifaces;
  final int lanPeers;
  final bool lanListening;
  final RelayVerdict relay;
  final int? rttMs;
  final String? lastError;
}

/// A socket or HTTP failure from the relay probe.
RelayVerdict verdictOfRelay(Object error) {
  if (error is RelayException) {
    if (error.status == 429) return RelayVerdict.limited;
    if (error.status == 403 && error.code == 'device_revoked') {
      return RelayVerdict.revoked;
    }
    if (error.status == 401 || error.status == 403) {
      return RelayVerdict.unauthorized;
    }
    return RelayVerdict.down;
  }
  if (error is TimeoutException) return RelayVerdict.down;
  if (error is HandshakeException || error is TlsException) {
    return RelayVerdict.down;
  }
  final s = error.toString().toLowerCase();
  if (s.contains('failed host lookup') ||
      s.contains('name or service not known') ||
      s.contains('nodename nor servname') ||
      s.contains('no address associated with hostname') ||
      s.contains('temporary failure in name resolution')) {
    return RelayVerdict.dns;
  }
  if (s.contains('network is unreachable') ||
      s.contains('network unreachable') ||
      s.contains('no route to host')) {
    return RelayVerdict.offline;
  }
  return RelayVerdict.down;
}

List<DiagLine> diagnose(DiagInput input) {
  final real = input.ifaces.where((i) => !i.skipped && i.ips.isNotEmpty);
  final vpn = input.ifaces.where((i) => i.skipped && i.ips.isNotEmpty);
  final hasReal = real.isNotEmpty;
  final hasVpn = vpn.isNotEmpty;
  final names = [
    for (final i in input.ifaces) i.skipped ? '${i.name} (vpn)' : i.name,
  ].join(', ');

  final net = !hasReal && !hasVpn
      ? const DiagLine(DiagCode.netOffline, DiagLevel.bad)
      : !hasReal && hasVpn
      ? DiagLine(DiagCode.netVpn, DiagLevel.warn, extra: names)
      : DiagLine(DiagCode.netUp, DiagLevel.ok, extra: names);

  final DiagLine lan;
  if (!hasReal && !hasVpn) {
    lan = const DiagLine(DiagCode.lanOffline, DiagLevel.bad);
  } else if (!hasReal && hasVpn) {
    lan = const DiagLine(DiagCode.lanVpn, DiagLevel.bad);
  } else if (!input.lanListening) {
    lan = const DiagLine(DiagCode.lanDown, DiagLevel.warn);
  } else if (input.lanPeers > 0) {
    lan = DiagLine(DiagCode.lanPeers, DiagLevel.ok, n: input.lanPeers);
  } else {
    lan = const DiagLine(DiagCode.lanQuiet, DiagLevel.warn);
  }

  final relay = switch (input.relay) {
    RelayVerdict.none => const DiagLine(DiagCode.relayNone, DiagLevel.warn),
    RelayVerdict.ok => DiagLine(DiagCode.relayOk, DiagLevel.ok, n: input.rttMs),
    RelayVerdict.offline => const DiagLine(
      DiagCode.relayOffline,
      DiagLevel.bad,
    ),
    RelayVerdict.dns => const DiagLine(DiagCode.relayDns, DiagLevel.bad),
    RelayVerdict.down => const DiagLine(DiagCode.relayDown, DiagLevel.bad),
    RelayVerdict.unauthorized => const DiagLine(
      DiagCode.relayUnauthorized,
      DiagLevel.bad,
    ),
    RelayVerdict.revoked => const DiagLine(
      DiagCode.relayRevoked,
      DiagLevel.bad,
    ),
    RelayVerdict.limited => const DiagLine(
      DiagCode.relayLimited,
      DiagLevel.warn,
    ),
  };

  final lines = <DiagLine>[net, lan, relay];
  final err = input.lastError?.trim();
  if (err != null && err.isNotEmpty) {
    lines.add(DiagLine(DiagCode.lastError, DiagLevel.warn, extra: err));
  }
  return lines;
}
