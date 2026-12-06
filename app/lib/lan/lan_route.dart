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
bool lanIfaceSkipped(String name) {
  final n = name.toLowerCase();
  const prefixes = [
    'lo',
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
  return false;
}
