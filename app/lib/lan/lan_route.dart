/// When an outgoing item goes over LAN instead of the relay.
///
/// "All devices" is one row. Sending it both ways would duplicate it, so
/// auto mode uses LAN only when every other paired device is on the LAN
/// right now. Anyone offline means the relay, which keeps a copy for them.
library;

enum LanMode {
  auto,
  lan,
  relay;

  static LanMode parse(String? raw) => switch (raw) {
    'lan' => LanMode.lan,
    'relay' => LanMode.relay,
    _ => LanMode.auto,
  };

  String get wire => name;
}

/// Device ids to deliver to over LAN.
///
/// Null means "use the relay". An empty list means LAN-only and nobody is
/// here, so the outbox should wait.
List<String>? lanTargets({
  required LanMode mode,
  required List<String> otherPeers,
  required Map<String, DateTime> live,
  required DateTime now,
  Duration fresh = const Duration(seconds: 20),
}) {
  if (mode == LanMode.relay) return null;
  bool online(String id) {
    final seen = live[id];
    return seen != null && now.difference(seen) <= fresh;
  }

  final here = [
    for (final id in otherPeers)
      if (online(id)) id,
  ];
  if (mode == LanMode.lan) return here;
  if (otherPeers.isEmpty || here.length != otherPeers.length) return null;
  return here;
}

/// Virtual and tunnel interfaces. Multicast on these is noise or a VPN leak.
///
/// `lo` is only the Linux loopback (`lo`, `lo0`). The Windows name
/// "Local Area Connection" starts with the same letters and is a real NIC.
/// Windows also names a VirtualBox host-only NIC "Ethernet 3"; that case
/// is the host address in [ips], usually `192.168.56.1`.
bool lanIfaceSkipped(String name, [Iterable<String> ips = const []]) {
  final n = name.toLowerCase();
  if (n == 'lo' || _loDevice(n) || n.contains('loopback')) return true;
  const prefixes = [
    'tun',
    'tap',
    'wg',
    'docker',
    'veth',
    'br-',
    'virbr',
    'tailscale',
    'zt',
  ];
  for (final p in prefixes) {
    if (n == p || n.startsWith(p)) return true;
  }
  const virtual = [
    'vethernet',
    'wsl',
    'hyper-v',
    'hyperv',
    'vmware',
    'vmnet',
    'virtualbox',
    'vboxnet',
    'vbox',
    'teredo',
    'isatap',
    'bluetooth',
    'zerotier',
    'hamachi',
    'npcap',
    'wireguard',
    'amnezia',
    'vpn',
  ];
  for (final p in virtual) {
    if (n.contains(p)) return true;
  }
  for (final ip in ips) {
    if (lanHostOnlyAddr(ip)) return true;
  }
  return false;
}

/// Hypervisor host-only / NAT gateways on this machine.
/// A guest on the same subnet keeps a different address and stays eligible.
bool lanHostOnlyAddr(String ip) {
  const hosts = {
    '192.168.56.1',
    '192.168.57.1',
    '192.168.59.1',
    '192.168.137.1',
    '192.168.138.1',
  };
  return hosts.contains(ip);
}

bool _loDevice(String name) {
  if (!name.startsWith('lo') || name.length < 3) return false;
  final c = name.codeUnitAt(2);
  return c >= 0x30 && c <= 0x39;
}
