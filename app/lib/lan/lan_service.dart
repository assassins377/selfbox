/// HTTP receiver plus UDP discovery for one running app.
library;

import 'dart:io';
import 'dart:typed_data';

import '../crypto/mbx_crypto.dart';
import '../protocol/constants.dart';
import 'lan_discovery.dart';
import 'lan_server.dart';

class LanService {
  LanService({
    required this.identity,
    required this.spaceId,
    required this.alias,
    required this.directory,
    required this.pkFor,
    required this.onCommitted,
    bool Function()? autoAccept,
    this.port = kLanPort,
  }) : autoAccept = autoAccept ?? _always;

  final DeviceIdentity identity;
  final String spaceId;
  final String Function() alias;
  final Directory directory;
  final Future<Uint8List?> Function(String deviceId) pkFor;
  final Future<void> Function(LanCommitted item) onCommitted;
  final bool Function() autoAccept;
  final int port;

  LanServer? _server;
  LanDiscovery? _discovery;
  void Function()? onChanged;

  Map<String, LanSight> live() => _discovery?.live() ?? const {};

  Set<String> get manualHosts => _discovery?.manualHosts ?? <String>{};

  Future<void> start() async {
    final server = LanServer(
      directory: directory,
      deviceId: identity.deviceId,
      alias: alias,
      pkFor: pkFor,
      onCommitted: onCommitted,
      autoAccept: autoAccept,
    );
    await server.start(port: port);
    _server = server;
    final discovery = LanDiscovery(
      identity: identity,
      spaceId: spaceId,
      alias: alias,
      httpPort: server.port,
      pkFor: pkFor,
    );
    discovery.onChanged = () => onChanged?.call();
    _discovery = discovery;
    await discovery.start(udpPort: port);
  }

  Future<void> stop() async {
    await _discovery?.stop();
    _discovery = null;
    await _server?.close();
    _server = null;
  }
}

bool _always() => true;
