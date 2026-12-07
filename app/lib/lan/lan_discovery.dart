/// UDP multicast and broadcast hello. One socket per real interface.
/// mDNS is a later channel; multicast, broadcast and a manual IP cover a
/// guest Wi-Fi that drops IGMP.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../crypto/mbx_crypto.dart';
import '../protocol/constants.dart';
import 'lan_bind.dart';
import 'lan_client.dart';
import 'lan_hello.dart';
import 'lan_route.dart';

class LanSight {
  LanSight({
    required this.deviceId,
    required this.pk,
    required this.address,
    required this.port,
    required this.alias,
    required this.seen,
  });

  final String deviceId;
  final Uint8List pk;
  final InternetAddress address;
  final int port;
  final String alias;
  DateTime seen;
}

class LanDiscovery {
  LanDiscovery({
    required this.identity,
    required this.spaceId,
    required this.alias,
    required this.httpPort,
    required this.pkFor,
    this.fresh = const Duration(seconds: 20),
    this.requireProbe = true,
  });

  final DeviceIdentity identity;
  final String spaceId;
  final String Function() alias;
  final int httpPort;

  /// Paired key for [deviceId], or null. A verified hello whose key does not
  /// match this is ignored.
  final Future<Uint8List?> Function(String deviceId) pkFor;
  final Duration fresh;

  /// Tests that only check the datagram set this false.
  final bool requireProbe;

  /// Extra IPv4 addresses to probe (the "type an IP" path).
  final manualHosts = <String>{};

  final _peers = <String, LanSight>{};
  var _udpPort = kLanPort;
  final _sockets = <RawDatagramSocket>[];
  final _outgoing = <RawDatagramSocket>[];
  final _subs = <StreamSubscription<RawSocketEvent>>[];
  Timer? _announce;
  Timer? _burstA;
  Timer? _burstB;
  var _closed = false;

  void Function()? onChanged;

  Map<String, LanSight> live([DateTime? now]) {
    final clock = now ?? DateTime.now();
    _peers.removeWhere((_, s) => clock.difference(s.seen) > fresh);
    return Map.unmodifiable(_peers);
  }

  /// [bind] forces specific addresses (loopback tests). Otherwise every
  /// non-tunnel IPv4 interface gets its own socket. Windows listens on
  /// 0.0.0.0 instead, because a unicast bind misses the multicast group.
  Future<void> start({
    List<InternetAddress>? bind,
    int udpPort = kLanPort,
  }) async {
    _closed = false;
    _udpPort = udpPort == 0 ? kLanPort : udpPort;
    if (bind != null) {
      for (final addr in bind) {
        _watch(await _bind(addr, udpPort));
      }
    } else if (lanListenAny(Platform.operatingSystem)) {
      await _startWindows(udpPort);
    } else {
      await _startPerInterface(udpPort);
    }
    if (udpPort == 0 && _sockets.isNotEmpty) _udpPort = _sockets.first.port;
    await _sendHello();
    _burstA = Timer(const Duration(milliseconds: 500), _sendHello);
    _burstB = Timer(const Duration(seconds: 2), _sendHello);
    _announce = Timer.periodic(const Duration(seconds: 15), (_) {
      _sendHello();
    });
  }

  Future<List<({NetworkInterface iface, InternetAddress addr})>>
  _lanIfaces() async {
    final ifaces = await NetworkInterface.list(
      includeLinkLocal: false,
      type: InternetAddressType.IPv4,
    );
    final out = <({NetworkInterface iface, InternetAddress addr})>[];
    for (final iface in ifaces) {
      final ips = [
        for (final a in iface.addresses)
          if (a.type == InternetAddressType.IPv4 && !a.isLoopback) a.address,
      ];
      if (lanIfaceSkipped(iface.name, ips)) continue;
      if (ips.isEmpty) continue;
      out.add((iface: iface, addr: InternetAddress(ips.first)));
    }
    return out;
  }

  Future<RawDatagramSocket> _bind(InternetAddress addr, int port) async {
    final s = await RawDatagramSocket.bind(
      addr,
      port,
      reuseAddress: true,
      reusePort: lanReusePort(Platform.operatingSystem),
    );
    try {
      s.broadcastEnabled = true;
    } on Object {
      // Windows loopback and some NICs throw SocketException errno 1231
      // (ERROR_NETWORK_UNREACHABLE) here. The socket still receives unicast.
    }
    return s;
  }

  Future<void> _startPerInterface(int udpPort) async {
    for (final face in await _lanIfaces()) {
      try {
        final s = await _bind(face.addr, udpPort);
        try {
          s.joinMulticast(InternetAddress(kMulticastGroup), face.iface);
        } on Object {
          // The socket can still send and receive unicast and broadcast.
        }
        _watch(s);
      } on Object {
        // This interface refused the port. The others may still work.
      }
    }
    if (_sockets.isEmpty) {
      final s = await _bind(InternetAddress.anyIPv4, udpPort);
      try {
        s.joinMulticast(InternetAddress(kMulticastGroup));
      } on Object {
        // Broadcast hello still goes out.
      }
      _watch(s);
    }
  }

  /// One socket on 0.0.0.0 receives the group. A second socket per interface
  /// only sends, from that interface's address, so each NIC announces itself.
  Future<void> _startWindows(int udpPort) async {
    final listen = await _bind(InternetAddress.anyIPv4, udpPort);
    final group = InternetAddress(kMulticastGroup);
    final senders = <RawDatagramSocket>[];
    for (final face in await _lanIfaces()) {
      try {
        // Membership is by this NIC's own address. joinMulticast() with no
        // interface lets Windows pick the first adapter, often WSL, Hyper-V
        // or VMware, and the physical LAN then stays quiet.
        listen.setRawOption(
          RawSocketOption(
            kIpProtoIp,
            kIpAddMembership,
            windowsMulticastMembership(group.rawAddress, face.addr.rawAddress),
          ),
        );
      } on Object {
        // errno 1231: this NIC has no route. The others still join.
      }
      try {
        senders.add(await _bind(face.addr, 0));
      } on Object {
        // This NIC can still be reached through the shared listener.
      }
    }
    // The listener is first so an ephemeral request port is its port, not a
    // sender's. Senders stay out of that role: they only announce.
    _watch(listen, send: senders.isEmpty);
    for (final tx in senders) {
      _watch(tx);
    }
  }

  void _watch(RawDatagramSocket s, {bool send = true}) {
    _sockets.add(s);
    if (send) _outgoing.add(s);
    _subs.add(
      s.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = s.receive();
        if (dg == null) return;
        unawaited(_onDatagram(dg.data, dg.address));
      }, onError: (_) {}),
    );
  }

  Future<void> _sendHello({bool bye = false}) async {
    if (_closed || _outgoing.isEmpty) return;
    final hello = await LanHello.sign(
      identity,
      spaceId,
      port: httpPort,
      alias: alias(),
      bye: bye,
    );
    final bytes = utf8.encode(jsonEncode(hello.toJson()));
    if (bytes.length > kLanHelloMaxBytes) return;
    for (final s in _outgoing) {
      try {
        s.send(bytes, InternetAddress(kMulticastGroup), _udpPort);
        s.send(bytes, InternetAddress('255.255.255.255'), _udpPort);
      } on Object {
        // A down interface should not stop the others.
      }
    }
    await _probeManual();
  }

  Future<void> _probeManual() async {
    for (final host in manualHosts.toList()) {
      final addr = InternetAddress.tryParse(host);
      if (addr == null || addr.type != InternetAddressType.IPv4) continue;
      final health = await LanClient.probe(addr, httpPort);
      if (health == null || health.deviceId == identity.deviceId) continue;
      final known = await pkFor(health.deviceId);
      if (known == null) continue;
      _remember(
        LanSight(
          deviceId: health.deviceId,
          pk: known,
          address: addr,
          port: httpPort,
          alias: health.alias,
          seen: DateTime.now(),
        ),
      );
    }
  }

  Future<void> _onDatagram(List<int> data, InternetAddress from) async {
    if (from.type != InternetAddressType.IPv4) return;
    final parsed = await readLanHello(
      data,
      spaceId: spaceId,
      selfId: identity.deviceId,
    );
    final hello = parsed.hello;
    if (hello == null) return;
    if (hello.bye) {
      if (_peers.remove(hello.deviceId) != null) onChanged?.call();
      return;
    }
    final known = await pkFor(hello.deviceId);
    if (known == null || !_eq(known, hello.pk)) return;
    if (requireProbe) {
      final health = await LanClient.probe(from, hello.port);
      if (health == null || health.deviceId != hello.deviceId) return;
    }
    _remember(
      LanSight(
        deviceId: hello.deviceId,
        pk: hello.pk,
        address: from,
        port: hello.port,
        alias: hello.alias,
        seen: DateTime.now(),
      ),
    );
  }

  void _remember(LanSight sight) {
    _peers[sight.deviceId] = sight;
    onChanged?.call();
  }

  Future<void> stop() async {
    _closed = true;
    _announce?.cancel();
    _burstA?.cancel();
    _burstB?.cancel();
    try {
      await _sendHello(bye: true);
    } on Object {
      // Shutting down.
    }
    for (final s in _subs) {
      await s.cancel();
    }
    for (final s in _sockets) {
      s.close();
    }
    _subs.clear();
    _outgoing.clear();
    _sockets.clear();
    _peers.clear();
  }
}

bool _eq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
