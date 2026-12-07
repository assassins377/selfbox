/// How the LAN UDP sockets are opened.
///
/// Linux and Android need SO_REUSEPORT: one socket per interface shares port
/// 18764 and each can receive the multicast. Windows has no such option. Dart
/// prints `reusePort not supported for Windows` and ignores the flag, then a
/// socket bound to a unicast address misses the group. Windows listens once
/// on 0.0.0.0 and sends from each interface.
library;

import 'dart:typed_data';

/// Pass [RawDatagramSocket.bind]'s `reusePort`. Never on Windows.
bool lanReusePort(String operatingSystem) => operatingSystem != 'windows';

/// One listening socket for every IPv4 address, instead of one per interface.
bool lanListenAny(String operatingSystem) => operatingSystem == 'windows';

/// `IPPROTO_IP`.
const int kIpProtoIp = 0;

/// `IP_ADD_MEMBERSHIP` (Windows and Linux).
const int kIpAddMembership = 12;

/// 8-byte `ip_mreq`: multicast group, then the interface's own IPv4 address.
///
/// Windows [NetworkInterface.index] is the IPv6 index, so joining by that
/// index misses the LAN. The interface address selects the NIC directly.
Uint8List windowsMulticastMembership(List<int> group, List<int> iface) {
  if (group.length != 4 || iface.length != 4) {
    throw ArgumentError('IPv4 only');
  }
  return Uint8List.fromList([...group, ...iface]);
}
