/// App core: account (space membership), outbox worker, receive loop.
/// Pure Dart (dart:io) so it runs in unit tests against a real relayd.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart';

import '../app_identity.dart';
import '../crypto/mbx_crypto.dart';
import '../data/app_database.dart';
import '../protocol/codec.dart';
import '../protocol/constants.dart';
import '../protocol/item_id.dart';
import '../protocol/pair_code.dart';
import '../lan/lan_discovery.dart';
import '../lan/lan_files.dart';
import '../lan/lan_route.dart';
import '../lan/lan_server.dart';
import '../lan/lan_service.dart';
import '../lan/lan_client.dart';
import '../platform/background_policy.dart';
import '../platform/desktop_autostart.dart';
import '../platform/desktop_channel.dart';
import '../platform/foreground.dart';
import '../platform/multicast_lock.dart';
import '../protocol/pairing.dart';
import '../relay/proxy.dart';
import '../relay/relay_client.dart';
import '../transfer/mbx_transfer.dart';
import 'secret_store.dart';

const _kAccountKey = 'selfbox.account.v1';
const _kCursor = 'relay_cursor';

/// Persisted (in [SecretStore]) membership of one space.
class Account {
  Account({
    required this.relayUrl,
    required this.spaceId,
    required this.kSpace,
    required this.deviceSeed,
    required this.deviceId,
    required this.alias,
    this.proxy,
    this.token,
    this.tokenExp,
  });
  String relayUrl;
  final String spaceId;
  final Uint8List kSpace;
  final Uint8List deviceSeed;
  final String deviceId;
  String alias;
  String? proxy;
  String? token;
  int? tokenExp;

  Map<String, Object?> toJson() => {
    'v': 1,
    'relay_url': relayUrl,
    'space_id': spaceId,
    'k_space': b64uEncode(kSpace),
    'device_seed': b64uEncode(deviceSeed),
    'device_id': deviceId,
    'alias': alias,
    'proxy': proxy,
    'token': token,
    'token_exp': tokenExp,
  };

  static Account fromJson(Map<String, dynamic> j) => Account(
    relayUrl: j['relay_url'] as String,
    spaceId: j['space_id'] as String,
    kSpace: b64uDecode(j['k_space'] as String),
    deviceSeed: b64uDecode(j['device_seed'] as String),
    deviceId: j['device_id'] as String,
    alias: j['alias'] as String,
    proxy: j['proxy'] as String?,
    token: j['token'] as String?,
    tokenExp: j['token_exp'] as int?,
  );
}

enum RelayConn { none, connecting, online, offline }

class EngineStatus {
  const EngineStatus(this.conn, {this.error, this.pendingOut = 0});
  final RelayConn conn;
  final String? error;
  final int pendingOut;
}

class DeviceInfo {
  DeviceInfo(
    this.deviceId,
    this.alias,
    this.type,
    this.lastSeen,
    this.revoked,
    this.isSelf,
  );
  final String deviceId;
  final String? alias;
  final String? type;
  final int lastSeen;
  final bool revoked;
  final bool isSelf;
}

/// Why a reverse-pairing step failed (mapped to localized text in the UI).
enum PairFailure {
  badCode,
  notFound,
  alreadyAnswered,
  otherRelay,
  expired,
  cancelled,
  corrupt,
}

class PairingException implements Exception {
  PairingException(this.failure);
  final PairFailure failure;
  @override
  String toString() => 'PairingException($failure)';
}

/// New device side of reverse pairing: what to show while waiting.
class PairingSession {
  PairingSession._({
    required this.code,
    required this.relayUrl,
    required this.verification,
    required this.expiresAt,
    required this.alias,
    required this.proxy,
    required this.identity,
    required this.eph,
  });

  final PairCode code;
  final String relayUrl;

  /// 6-digit code that must match the one on the existing device.
  final String verification;
  final DateTime expiresAt;
  final String alias;
  final String? proxy;
  final DeviceIdentity identity;
  final PairEphemeral eph;
  final _cancel = Completer<void>();
  bool get cancelled => _cancel.isCompleted;

  /// Content of the QR code.
  String get uri => PairTarget.toUri(code, relayUrl);

  /// Stops [SyncEngine.awaitPairing] (it throws [PairFailure.cancelled]).
  void cancel() {
    if (!_cancel.isCompleted) _cancel.complete();
  }
}

/// Existing device side: a verified request waiting for the user's approval.
class PairRequestInfo {
  PairRequestInfo._(this._code, this._data, this.verification);
  final PairCode _code;
  final PairRequestData _data;
  final String verification;
  String get alias => _data.alias;
  String get deviceType => _data.deviceType;
  String get deviceId => _data.deviceId;
}

class SyncEngine {
  SyncEngine({
    required this.db,
    required this.secrets,
    required this.dataDir,
    required this.downloadDir,
    this.autoDownloadLimit = 25 << 20,
    this.deviceType = 'app',
    this.chunkSize = kDefaultChunkSize,
    this.longPollWait = 25,
  });

  final AppDatabase db;
  final SecretStore secrets;

  /// Private app data (outbox resume state).
  final Directory dataDir;

  /// Where received files are published.
  Directory downloadDir;
  final int autoDownloadLimit;
  final String deviceType;
  final int chunkSize;
  final int longPollWait;

  /// `auto`, `lan`, or `relay`. Loaded from kv `lan.mode`.
  String lanMode = 'auto';

  /// Comma-separated IPv4 addresses from kv `lan.manual`.
  String lanManual = '';

  /// kv `ui.theme`: `system`, `light`, or `dark`.
  String uiTheme = 'system';

  /// kv `ui.locale`. Empty means follow the device language.
  String uiLocale = '';

  /// Android: keep receiving while the screen is off. kv `bg.keep`.
  bool keepAwake = false;

  /// Linux/Windows: start this executable at login. kv `desktop.autostart`.
  bool launchAtLogin = false;

  /// Linux/Windows: the close button hides the window. kv `desktop.hide`.
  bool hideToTray = false;

  Account? account;
  LanService? _lan;
  final _lanCtl = StreamController<Set<String>>.broadcast();
  Set<String> lanNow = const {};
  SpaceContext? _space;
  RelayClient? _client;
  bool _running = false;
  Completer<void>? _outboxWake;
  Completer<void>? _rxStop;
  Future<void>? _outboxLoop;
  Future<void>? _rxLoop;
  final _downloads = <String, Future<void>>{};
  final _activeTransfers = <String>{};
  final _cancel = <String>{};
  Future<void>? _draining;
  bool _drainAgain = false;
  StreamSubscription<Map<String, dynamic>>? _wsSub;

  final _statusCtl = StreamController<EngineStatus>.broadcast();
  EngineStatus _status = const EngineStatus(RelayConn.none);
  EngineStatus get status => _status;
  Stream<EngineStatus> get statusStream => _statusCtl.stream;
  void _setStatus(RelayConn c, {String? error}) async {
    _status = EngineStatus(c, error: error, pendingOut: _status.pendingOut);
    _statusCtl.add(_status);
  }

  bool get hasAccount => account != null;
  String? get deviceId => account?.deviceId;

  /// Device ids currently reachable on the LAN.
  Stream<Set<String>> get lanOnline => _lanCtl.stream;

  /// The LAN listener is up. False when the bind failed or the engine stopped.
  bool get lanListening => _lan != null;

  /// One authenticated relay round trip, for the diagnostic screen.
  /// Throws [RelayException] or a socket error. Does nothing useful without
  /// an account; the caller checks that first.
  Future<void> touchRelay() async {
    final c = _client;
    if (c == null) throw StateError('no relay');
    await c.devices().timeout(const Duration(seconds: 8));
  }

  // ------------------------------------------------------------ account

  Future<void> load() async {
    uiTheme = _kvTheme(await db.getKv('ui.theme'));
    uiLocale = await db.getKv('ui.locale') ?? '';
    lanMode = LanMode.parse(await db.getKv('lan.mode')).wire;
    lanManual = await db.getKv('lan.manual') ?? '';
    keepAwake = (await db.getKv('bg.keep')) == '1';
    launchAtLogin = (await db.getKv('desktop.autostart')) == '1';
    hideToTray = (await db.getKv('desktop.hide')) == '1';
    final s = await secrets.read(_kAccountKey);
    if (s == null) return;
    account = Account.fromJson(jsonDecode(s) as Map<String, dynamic>);
    await _open();
    await db.recoverAfterRestart();
  }

  Future<void> _saveAccount() =>
      secrets.write(_kAccountKey, jsonEncode(account!.toJson()));

  Future<void> _open() async {
    final a = account!;
    _space = SpaceContext(
      kSpace: a.kSpace,
      spaceId: a.spaceId,
      identity: await DeviceIdentity.fromSeed(a.deviceSeed),
    );
    _client?.close();
    _client = _newClient(a.relayUrl, a.proxy, _space!.identity);
    if (a.token != null && a.tokenExp != null) {
      _client!.restoreSession(
        a.token!,
        DateTime.fromMillisecondsSinceEpoch(a.tokenExp! * 1000),
      );
    }
    await db
        .into(db.peers)
        .insertOnConflictUpdate(
          PeersCompanion.insert(
            deviceId: a.deviceId,
            alias: Value(a.alias),
            isSelf: const Value(true),
          ),
        );
  }

  static RelayClient _newClient(
    String url,
    String? proxy,
    DeviceIdentity? id,
  ) => RelayClient(
    _normalizeRelay(url),
    identity: id,
    http: relayHttpClient(ProxyConfig.parse(proxy)),
  );

  /// Accepts `https://host` and appends the default `/mbx/v1` prefix.
  static Uri _normalizeRelay(String url) {
    var u = Uri.parse(url.trim());
    if (!u.hasScheme || u.host.isEmpty) {
      throw const FormatException('relay URL must be http(s)://host[:port]/…');
    }
    if (u.path.isEmpty || u.path == '/') u = u.replace(path: '/mbx/v1');
    return u;
  }

  Future<void> _persistSession() async {
    final a = account;
    final s = _client?.session;
    if (a == null || s == null || s.$1 == a.token) return;
    a.token = s.$1;
    a.tokenExp = s.$2.millisecondsSinceEpoch ~/ 1000;
    await _saveAccount();
  }

  Future<Uint8List> _encProfile(
    Uint8List kSpace,
    String id,
    String alias,
  ) async => sealEnvelope(await deriveProfileKey(kSpace), profileAad(id), {
    'alias': alias,
    'deviceType': deviceType,
    'model': Platform.operatingSystem,
  });

  Future<void> createSpace({
    required String relayUrl,
    required String bootstrapToken,
    required String alias,
    String? proxy,
  }) async {
    if (account != null) throw StateError('already in a space');
    ProxyConfig.parse(proxy);
    final kSpace = randomBytes(32);
    final spaceId = await deriveSpaceId(kSpace);
    final id = await DeviceIdentity.generate();
    final c = _newClient(relayUrl, proxy, null);
    try {
      await c.createSpace(
        bootstrapToken: bootstrapToken.trim(),
        spaceId: spaceId,
        devicePk: id.publicKey,
        encProfile: await _encProfile(kSpace, id.deviceId, alias),
      );
    } finally {
      c.close();
    }
    account = Account(
      relayUrl: _normalizeRelay(relayUrl).toString(),
      spaceId: spaceId,
      kSpace: kSpace,
      deviceSeed: id.seed,
      deviceId: id.deviceId,
      alias: alias,
      proxy: _emptyToNull(proxy),
    );
    await _saveAccount();
    await db.setKv(_kCursor, '0');
    await _open();
  }

  Future<void> join({
    required String link,
    required String alias,
    String? proxy,
    String? relayOverride,
  }) async {
    if (account != null) throw StateError('already in a space');
    ProxyConfig.parse(proxy);
    final p = PairingLink.parse(link.trim());
    final relay = _emptyToNull(relayOverride) ?? p.relayUrl;
    if (relay == null || p.inviteToken == null) {
      throw const FormatException('link has no relay invite (LAN pairing: P4)');
    }
    await _joinWithInvite(
      relay: relay,
      spaceId: p.spaceId,
      kSpace: p.kSpace,
      invite: p.inviteToken!,
      alias: alias,
      proxy: proxy,
      identity: await DeviceIdentity.generate(),
    );
  }

  Future<void> _joinWithInvite({
    required String relay,
    required String spaceId,
    required Uint8List kSpace,
    required String invite,
    required String alias,
    required String? proxy,
    required DeviceIdentity identity,
  }) async {
    if (await deriveSpaceId(kSpace) != spaceId) {
      throw const FormatException('link is corrupt (space_id/K_space)');
    }
    final c = _newClient(relay, proxy, null);
    try {
      await c.joinDevice(
        spaceId: spaceId,
        inviteToken: invite,
        devicePk: identity.publicKey,
        encProfile: await _encProfile(kSpace, identity.deviceId, alias),
      );
    } finally {
      c.close();
    }
    account = Account(
      relayUrl: _normalizeRelay(relay).toString(),
      spaceId: spaceId,
      kSpace: kSpace,
      deviceSeed: identity.seed,
      deviceId: identity.deviceId,
      alias: alias,
      proxy: _emptyToNull(proxy),
    );
    await _saveAccount();
    await db.setKv(_kCursor, '0');
    await _open();
  }

  // ------------------------------------------------- reverse pairing (QR)

  /// New device: registers an encrypted pairing request on the relay and
  /// returns what to show (QR/link, typed code, verification code).
  /// Follow with [awaitPairing]. No account is needed or created yet.
  Future<PairingSession> startPairing({
    required String relayUrl,
    required String alias,
    String? proxy,
  }) async {
    if (account != null) throw StateError('already in a space');
    ProxyConfig.parse(proxy);
    final relay = _normalizeRelay(relayUrl).toString();
    final id = await DeviceIdentity.generate();
    final eph = await PairEphemeral.generate();
    final c = _newClient(relay, proxy, null);
    try {
      // 30-bit ids: a collision is astronomically unlikely, but retry anyway.
      for (var attempt = 0; ; attempt++) {
        final code = PairCode.random();
        try {
          await c.createPairRequest(
            code.rid,
            await sealPairRequest(
              rid: code.rid,
              secret: code.secret,
              devicePk: id.publicKey,
              ephPk: eph.publicKey,
              alias: alias,
              deviceType: deviceType,
            ),
          );
        } on RelayException catch (e) {
          if (e.code == 'pair_exists' && attempt < 3) continue;
          rethrow;
        }
        return PairingSession._(
          code: code,
          relayUrl: relay,
          verification: pairVerificationCode(
            rid: code.rid,
            secret: code.secret,
            devicePk: id.publicKey,
            ephPk: eph.publicKey,
          ),
          expiresAt: DateTime.now().add(kPairTtl),
          alias: alias,
          proxy: _emptyToNull(proxy),
          identity: id,
          eph: eph,
        );
      }
    } finally {
      c.close();
    }
  }

  /// New device: waits (long-poll, survives network blips) for the existing
  /// device to answer, then decrypts K_space + invite and joins. Throws
  /// [PairingException] on expiry / cancel / a corrupt answer.
  Future<void> awaitPairing(PairingSession s) async {
    if (account != null) throw StateError('already in a space');
    final c = _newClient(s.relayUrl, s.proxy, null);
    try {
      var backoff = 1;
      while (true) {
        if (s.cancelled) throw PairingException(PairFailure.cancelled);
        if (DateTime.now().isAfter(s.expiresAt)) {
          throw PairingException(PairFailure.expired);
        }
        try {
          final r = await Future.any([
            c.getPairRequest(s.code.rid, wait: longPollWait),
            s._cancel.future.then((_) => null),
          ]);
          if (r == null) throw PairingException(PairFailure.cancelled);
          backoff = 1;
          if (r.resp == null) continue;
          Map<String, Object?> p;
          try {
            p = await openPairResponse(
              rid: s.code.rid,
              secret: s.code.secret,
              devicePk: s.identity.publicKey,
              mine: s.eph,
              wire: r.resp!,
            );
          } on MbxDecryptError {
            throw PairingException(PairFailure.corrupt);
          }
          if (s.cancelled) throw PairingException(PairFailure.cancelled);
          await _joinFromPairPayload(s, p);
          return;
        } on RelayException catch (e) {
          if (e.status == 404) throw PairingException(PairFailure.expired);
          if (e.status == 429 || e.status >= 500) {
            await Future<void>.delayed(Duration(seconds: backoff));
            backoff = min(backoff * 2, 15);
            continue;
          }
          rethrow;
        } on SocketException {
          await Future<void>.delayed(Duration(seconds: backoff));
          backoff = min(backoff * 2, 15);
        } on TimeoutException {
          // long-poll timed out client side: ask again
        } on HttpException {
          await Future<void>.delayed(Duration(seconds: backoff));
          backoff = min(backoff * 2, 15);
        }
      }
    } finally {
      c.close();
    }
  }

  Future<void> _joinFromPairPayload(
    PairingSession s,
    Map<String, Object?> p,
  ) async {
    final Uint8List kSpace;
    final String spaceId;
    final String invite;
    try {
      if (p['v'] != 1) throw PairingException(PairFailure.corrupt);
      kSpace = b64uDecode(p['k_space']! as String);
      spaceId = p['space_id']! as String;
      invite = p['invite']! as String;
      if (kSpace.length != 32 || !isId32(spaceId)) {
        throw PairingException(PairFailure.corrupt);
      }
    } on TypeError {
      throw PairingException(PairFailure.corrupt);
    } on FormatException {
      throw PairingException(PairFailure.corrupt);
    }
    try {
      await _joinWithInvite(
        relay: s.relayUrl,
        spaceId: spaceId,
        kSpace: kSpace,
        invite: invite,
        alias: s.alias,
        proxy: s.proxy,
        identity: s.identity,
      );
    } on FormatException {
      throw PairingException(PairFailure.corrupt);
    }
  }

  /// Existing device: reads a scanned `lsbox://pair` link or a typed code,
  /// decrypts the request and returns what the user must confirm.
  Future<PairRequestInfo> pairLookup(String input) async {
    final a = _need();
    final PairTarget t;
    try {
      t = PairTarget.parse(input);
    } on FormatException {
      throw PairingException(PairFailure.badCode);
    }
    if (t.relayUrl != null &&
        _normalizeRelay(t.relayUrl!).toString() !=
            _normalizeRelay(a.relayUrl).toString()) {
      throw PairingException(PairFailure.otherRelay);
    }
    final Uint8List env;
    try {
      env = (await _client!.getPairRequest(t.code.rid)).req;
    } on RelayException catch (e) {
      if (e.status == 404) throw PairingException(PairFailure.notFound);
      rethrow;
    }
    try {
      final d = await openPairRequest(
        rid: t.code.rid,
        secret: t.code.secret,
        envelope: env,
      );
      return PairRequestInfo._(
        t.code,
        d,
        pairVerificationCode(
          rid: t.code.rid,
          secret: t.code.secret,
          devicePk: d.devicePk,
          ephPk: d.ephPk,
        ),
      );
    } on MbxDecryptError {
      // Wrong secret or a forged/swapped request: treat as a bad code.
      throw PairingException(PairFailure.badCode);
    }
  }

  /// Existing device: after the user confirmed the matching codes, creates a
  /// one-time invite and delivers K_space + invite encrypted to the new
  /// device through the relay mailbox.
  Future<void> pairApprove(PairRequestInfo info) async {
    final a = _need();
    final invite = await _client!.createInvite();
    final wire = await sealPairResponse(
      rid: info._code.rid,
      secret: info._code.secret,
      request: info._data,
      payload: {
        'v': 1,
        'space_id': a.spaceId,
        'k_space': b64uEncode(a.kSpace),
        'invite': invite,
        'relay': a.relayUrl,
        'from': a.deviceId,
        'alias': a.alias,
      },
    );
    try {
      await _client!.deliverPair(info._code.rid, wire);
    } on RelayException catch (e) {
      if (e.status == 404) throw PairingException(PairFailure.notFound);
      if (e.code == 'pair_delivered') {
        throw PairingException(PairFailure.alreadyAnswered);
      }
      rethrow;
    } finally {
      await _persistSession();
    }
  }

  /// One-time pairing link (contains K_space: show only as QR / copy on demand).
  Future<String> invite() async {
    final a = _need();
    final tok = await _client!.createInvite();
    await _persistSession();
    return PairingLink(
      spaceId: a.spaceId,
      kSpace: a.kSpace,
      deviceId: a.deviceId,
      devicePk: _space!.identity.publicKey,
      alias: a.alias,
      relayUrl: a.relayUrl,
      inviteToken: tok,
    ).toUri();
  }

  /// Recovery key: K_space as base64url (BIP-39 words are a later phase).
  String recoveryKey() => b64uEncode(_need().kSpace);

  Future<List<DeviceInfo>> devices() async {
    final a = _need();
    final list = await _client!.devices();
    await _persistSession();
    final pk = await deriveProfileKey(a.kSpace);
    final out = <DeviceInfo>[];
    for (final d in list) {
      final id = d['device_id'] as String;
      String? alias;
      String? type;
      final ep = d['enc_profile'] as String?;
      if (ep != null && ep.isNotEmpty) {
        try {
          final prof = await openEnvelope(
            pk,
            profileAad(id),
            b64uDecode(ep),
            'profile',
          );
          alias = prof['alias'] as String?;
          type = prof['deviceType'] as String?;
        } on Object {
          alias = null;
        }
      }
      final revoked = d['revoked'] == true;
      final seen = (d['last_seen'] as num?)?.toInt() ?? 0;
      out.add(DeviceInfo(id, alias, type, seen, revoked, id == a.deviceId));
      await db
          .into(db.peers)
          .insertOnConflictUpdate(
            PeersCompanion.insert(
              deviceId: id,
              alias: Value(alias),
              pk: Value(d['pk'] as String?),
              isSelf: Value(id == a.deviceId),
              lastSeen: Value(seen),
              revoked: Value(revoked),
            ),
          );
    }
    return out;
  }

  Future<void> revoke(String deviceId) async {
    await _client!.revokeDevice(deviceId);
    await devices();
  }

  Future<void> updateSettings({
    String? relayUrl,
    String? proxy,
    String? alias,
  }) async {
    final a = _need();
    if (proxy != null) ProxyConfig.parse(proxy);
    if (relayUrl != null) a.relayUrl = _normalizeRelay(relayUrl).toString();
    if (proxy != null) a.proxy = _emptyToNull(proxy);
    if (alias != null && alias.trim().isNotEmpty) a.alias = alias.trim();
    a.token = null;
    a.tokenExp = null;
    await _saveAccount();
    final wasRunning = _running;
    await stop();
    await _open();
    if (wasRunning) start();
  }

  Future<void> setLanMode(String mode) async {
    lanMode = LanMode.parse(mode).wire;
    await db.setKv('lan.mode', lanMode);
  }

  Future<void> setKeepAwake(bool value) async {
    keepAwake = value;
    await db.setKv('bg.keep', value ? '1' : '0');
    await _syncForeground();
  }

  Future<void> setLaunchAtLogin(bool value) async {
    launchAtLogin = value;
    await db.setKv('desktop.autostart', value ? '1' : '0');
    await applyAutostart(enabled: value, appId: kAppId, name: kAppName);
  }

  /// Hiding sticks only when the tray icon exists. Otherwise the close button
  /// still quits, and the saved flag stays off.
  Future<void> setHideToTray(bool value) async {
    final applied = await setHideOnClose(value);
    hideToTray = value && applied;
    await db.setKv('desktop.hide', hideToTray ? '1' : '0');
  }

  /// Comma or space separated IPv4 addresses to probe when multicast is blocked.
  Future<void> setLanManual(String raw) async {
    final hosts = raw
        .split(RegExp(r'[,\s]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    lanManual = hosts.join(',');
    await db.setKv('lan.manual', hosts.isEmpty ? null : lanManual);
    final set = _lan?.manualHosts;
    if (set == null) return;
    set
      ..clear()
      ..addAll(hosts);
  }

  /// Forget the space on this device (history stays until the DB is wiped).
  Future<void> leave() async {
    await stop();
    _client?.close();
    _client = null;
    account = null;
    _space = null;
    await secrets.delete(_kAccountKey);
    await db.setKv(_kCursor, null);
  }

  Account _need() {
    final a = account;
    if (a == null) throw StateError('no space yet');
    return a;
  }

  // ------------------------------------------------------------ sending

  Future<String> queueText(String text) async {
    final a = _need();
    final id = newItemId();
    if (textFitsInMeta(text, senderDeviceId: a.deviceId)) {
      await db.enqueueOutgoing(
        ChatItemsCompanion.insert(
          id: id,
          direction: 'out',
          senderId: a.deviceId,
          kind: 'text',
          body: Value(text),
          size: Value(utf8.encode(text).length),
          state: ItemState.queued,
          createdAt: _nowMs(),
        ),
        null,
      );
    } else {
      // Protocol: text that does not fit in the 64 KiB meta envelope is a file.
      final dir = Directory('${dataDir.path}/outgoing/$id');
      await dir.create(recursive: true);
      final f = File('${dir.path}/message.txt');
      final bytes = utf8.encode(text);
      await f.writeAsBytes(bytes, flush: true);
      await db.enqueueOutgoing(
        ChatItemsCompanion.insert(
          id: id,
          direction: 'out',
          senderId: a.deviceId,
          kind: kindForName('message.txt'),
          fileName: const Value('message.txt'),
          size: Value(bytes.length),
          localPath: Value(f.absolute.path),
          state: ItemState.queued,
          createdAt: _nowMs(),
        ),
        f.absolute.path,
      );
    }
    _kickOutbox();
    return id;
  }

  Future<String> queueFile(String path) async {
    final a = _need();
    final f = File(path);
    final st = await f.stat();
    if (st.type != FileSystemEntityType.file) {
      throw FileSystemException('not a file', path);
    }
    final id = newItemId();
    final name = f.uri.pathSegments.last;
    await db.enqueueOutgoing(
      ChatItemsCompanion.insert(
        id: id,
        direction: 'out',
        senderId: a.deviceId,
        kind: kindForName(name),
        fileName: Value(name),
        size: Value(st.size),
        localPath: Value(f.absolute.path),
        state: ItemState.queued,
        createdAt: _nowMs(),
      ),
      f.absolute.path,
    );
    _kickOutbox();
    return id;
  }

  /// Stop the in-flight upload or download of [id]. A tap after the transfer
  /// has already finished is ignored, so a stale flag cannot block the next try.
  void cancelTransfer(String id) {
    if (_activeTransfers.contains(id)) _cancel.add(id);
  }

  void _beginTransfer(String id) {
    _activeTransfers.add(id);
    _cancel.remove(id);
    unawaited(_syncForeground());
  }

  void _endTransfer(String id) {
    _activeTransfers.remove(id);
    _cancel.remove(id);
    unawaited(_syncForeground());
  }

  Future<void> _syncForeground() async {
    final active = _activeTransfers.isNotEmpty;
    await setAndroidForeground(
      hold:
          _running &&
          holdForeground(keepAwake: keepAwake, transferActive: active),
      status: active ? 'transfer' : 'idle',
    );
  }

  Future<void> retry(String id) async {
    _cancel.remove(id);
    await (db.update(db.outbox)..where((t) => t.itemId.equals(id))).write(
      const OutboxCompanion(nextRetryAt: Value(0)),
    );
    await db.updateItem(
      id,
      const ChatItemsCompanion(
        state: Value(ItemState.queued),
        error: Value(null),
      ),
    );
    _kickOutbox();
  }

  void _kickOutbox() {
    _outboxWake?.complete();
    _outboxWake = null;
  }

  Future<void> _runOutbox() async {
    while (_running) {
      // Arm the wake-up before querying so a concurrent enqueue is not missed.
      _outboxWake = Completer<void>();
      final next = await db.nextOutbox(_nowMs());
      if (next == null) {
        final earliest =
            await (db.select(db.outbox)
                  ..orderBy([(t) => OrderingTerm.asc(t.nextRetryAt)])
                  ..limit(1))
                .getSingleOrNull();
        final delay = earliest == null
            ? const Duration(minutes: 5)
            : Duration(milliseconds: max(50, earliest.nextRetryAt - _nowMs()));
        await Future.any([_outboxWake!.future, Future<void>.delayed(delay)]);
        continue;
      }
      await _sendOne(next);
    }
  }

  /// Sends one outbox entry (public for tests).
  Future<void> _sendOne(OutboxData ob) async {
    final item = await db.itemById(ob.itemId);
    if (item == null) {
      await db.removeOutbox(ob.itemId);
      return;
    }
    _beginTransfer(item.id);
    var usedLan = false;
    try {
      await db.updateItem(
        item.id,
        const ChatItemsCompanion(state: Value(ItemState.uploading)),
      );
      try {
        if (_cancel.contains(item.id)) throw TransferCancelled();
        final lanTo = await _lanRecipients();
        if (lanTo != null && lanTo.isEmpty) {
          await db.deferOutbox(item.id, ob.attempts, _nowMs() + 5000, 'lan');
          await db.updateItem(
            item.id,
            const ChatItemsCompanion(
              state: Value(ItemState.queued),
              error: Value('lan'),
            ),
          );
          return;
        }
        usedLan = lanTo != null;
        final SendResult r;
        if (usedLan) {
          r = await _sendOverLan(item, ob, lanTo);
        } else if (item.kind == 'text') {
          r = await sendText(
            _client!,
            _space!,
            item.body ?? '',
            itemId: item.id,
            cancelled: () => _cancel.contains(item.id),
          );
        } else {
          final state = File('${dataDir.path}/outbox/${item.id}.json');
          var lastWrite = 0;
          r = await sendFile(
            _client!,
            _space!,
            File(ob.sourcePath ?? item.localPath!),
            stateFile: state,
            itemId: item.id,
            chunkSize: chunkSize,
            cancelled: () => _cancel.contains(item.id),
            onProgress: (p) {
              final now = _nowMs();
              if (now - lastWrite > 250 || p.done == p.total) {
                lastWrite = now;
                db.updateItem(
                  item.id,
                  ChatItemsCompanion(progress: Value(p.done / max(1, p.total))),
                );
              }
            },
          );
        }
        await db.transaction(() async {
          await db.updateItem(
            item.id,
            ChatItemsCompanion(
              state: const Value(ItemState.sent),
              progress: const Value(1),
              transport: Value(usedLan ? 'lan' : 'relay'),
              relaySeq: usedLan ? const Value<int?>(null) : Value(r.seq),
              error: const Value(null),
            ),
          );
          await db.removeOutbox(item.id);
        });
        await _persistSession();
        if (_status.conn != RelayConn.online) _setStatus(RelayConn.online);
      } on TransferCancelled {
        // Far nextRetryAt: the outbox loop must not send the file again
        // immediately. retry() clears it.
        await db.deferOutbox(item.id, ob.attempts, 1 << 62, 'cancelled');
        await db.updateItem(
          item.id,
          const ChatItemsCompanion(
            state: Value(ItemState.failed),
            error: Value('cancelled'),
          ),
        );
      } on TextTooLarge {
        await _promoteLongText(item);
      } on Object catch (e) {
        if (e is RelayException && e.status == 413 && item.kind == 'text') {
          await _promoteLongText(item);
          return;
        }
        final permanent =
            e is FileSystemException ||
            (!usedLan &&
                e is RelayException &&
                e.status >= 400 &&
                e.status < 500 &&
                e.status != 401 &&
                e.status != 408 &&
                e.status != 429);
        final attempts = ob.attempts + 1;
        final backoff = min(300000, 2000 * pow(2, min(attempts, 8)).toInt());
        await db.deferOutbox(
          item.id,
          attempts,
          permanent ? 1 << 62 : _nowMs() + backoff,
          _errText(e),
        );
        await db.updateItem(
          item.id,
          ChatItemsCompanion(
            state: Value(permanent ? ItemState.failed : ItemState.queued),
            error: Value(_errText(e)),
          ),
        );
        if (!permanent) _setStatus(RelayConn.offline, error: _errText(e));
      }
    } finally {
      _endTransfer(item.id);
    }
  }

  /// Rewrite a text row as message.txt and let the outbox send it as a file.
  Future<void> _promoteLongText(ChatItem item) async {
    final dir = Directory('${dataDir.path}/outgoing/${item.id}');
    await dir.create(recursive: true);
    final f = File('${dir.path}/message.txt');
    final bytes = utf8.encode(item.body ?? '');
    await f.writeAsBytes(bytes, flush: true);
    await db.updateItem(
      item.id,
      ChatItemsCompanion(
        kind: const Value('file'),
        fileName: const Value('message.txt'),
        localPath: Value(f.absolute.path),
        body: const Value(null),
        size: Value(bytes.length),
        state: const Value(ItemState.queued),
        error: const Value(null),
      ),
    );
    await (db.update(db.outbox)..where((t) => t.itemId.equals(item.id))).write(
      OutboxCompanion(
        sourcePath: Value(f.absolute.path),
        nextRetryAt: const Value(0),
      ),
    );
  }

  // ------------------------------------------------------------ receiving

  int get _cursorSync => _cursorCache;
  int _cursorCache = 0;

  /// Reads the whole feed after the cursor (serialized).
  Future<int> syncOnce({int wait = 0}) async {
    if (_draining != null) {
      _drainAgain = true;
      await _draining;
      // Still set: the owner had already left its read loop, so this pass
      // has to read the feed itself. A ping does not.
      if (!_drainAgain) return 0;
    }
    if (_draining != null) return syncOnce(wait: wait);
    final c = Completer<void>();
    _draining = c.future;
    var n = 0;
    try {
      _cursorCache = int.parse(await db.getKv(_kCursor) ?? '0');
      var first = true;
      do {
        _drainAgain = false;
        while (true) {
          final page = await _client!.feed(
            after: _cursorSync,
            wait: first ? wait : 0,
          );
          first = false;
          if (page.items.isEmpty) break;
          for (final j in page.items) {
            await _ingest(j);
            _cursorCache = (j['seq'] as num).toInt();
            await db.setKv(_kCursor, '$_cursorCache');
            n++;
          }
        }
      } while (_drainAgain);
      await _retryAcks();
      await _persistSession();
      if (_status.conn != RelayConn.online) _setStatus(RelayConn.online);
    } finally {
      _draining = null;
      c.complete();
    }
    return n;
  }

  Future<void> _ingest(Map<String, dynamic> j) async {
    final IncomingItem it;
    try {
      it = await openFeedItem(_space!, j);
    } on Object {
      return; // undecryptable / malformed: skip (never shown)
    }
    final existing = await db.itemById(it.itemId);
    if (it.deleted) {
      if (existing != null) await _markDeleted(existing);
      return;
    }
    if (existing != null) {
      if (existing.direction == 'out' && existing.relaySeq == null) {
        await db.updateItem(
          it.itemId,
          ChatItemsCompanion(
            relaySeq: Value(it.seq),
            state: const Value(ItemState.sent),
          ),
        );
      }
      return;
    }
    final mine = it.sender == account!.deviceId;
    final created = ((it.meta!['created_at'] as num?)?.toInt() ?? 0) * 1000;
    final isText = it.kind == 'text';
    await db
        .into(db.chatItems)
        .insert(
          ChatItemsCompanion.insert(
            id: it.itemId,
            direction: mine ? 'out' : 'in',
            senderId: it.sender,
            kind: it.kind,
            body: Value(it.text),
            fileName: Value(it.name),
            size: Value(it.size),
            sha256: Value(it.meta!['sha256'] as String?),
            relaySeq: Value(it.seq),
            state: isText || mine
                ? (mine ? ItemState.sent : ItemState.received)
                : ItemState.remote,
            progress: Value(isText ? 1 : 0),
            manifest: Value(isText ? null : jsonEncode(j)),
            createdAt: created > 0 ? created : _nowMs(),
            receivedAt: Value(_nowMs()),
          ),
          mode: InsertMode.insertOrIgnore,
        );
    if (mine) return;
    // Text is acked by _retryAcks once the row is received. Files are acked
    // only after a successful download.
    if (!isText && it.size <= autoDownloadLimit) {
      unawaited(download(it.itemId).catchError((_) {}));
    }
  }

  static String _ackKey(String id) => 'ack.$id';

  /// Ack one received item. 404/410 means the relay has nothing pending.
  Future<bool> _ackOne(String id) async {
    final client = _client;
    if (client == null) return false;
    try {
      await client.ack(id);
    } on RelayException catch (e) {
      if (e.status != 404 && e.status != 410) return false;
    } on Object {
      return false;
    }
    await db.setKv(_ackKey(id), '1');
    return true;
  }

  /// Incoming `received` rows whose ack never landed. Safe to repeat:
  /// the relay keeps the first acked_at and answers 404 after that.
  Future<void> _retryAcks() async {
    if (_client == null) return;
    final rows =
        await (db.select(db.chatItems)
              ..where((t) => t.direction.equals('in'))
              ..where((t) => t.state.equals(ItemState.received)))
            .get();
    if (rows.isEmpty) return;
    final known = await (db.select(
      db.kv,
    )..where((t) => t.key.like('ack.%'))).get();
    final done = {for (final k in known) k.key};
    for (final row in rows) {
      if (done.contains(_ackKey(row.id))) continue;
      if (await _ackOne(row.id)) done.add(_ackKey(row.id));
    }
  }

  Future<void> _markDeleted(ChatItem item) async {
    await _deleteLocalCopy(item);
    await db.updateItem(
      item.id,
      const ChatItemsCompanion(
        state: Value(ItemState.deleted),
        body: Value(null),
        fileName: Value(null),
        localPath: Value(null),
        manifest: Value(null),
      ),
    );
  }

  /// Drop a received copy and any resume partial. Never the sender's own file.
  Future<void> _deleteLocalCopy(ChatItem item) async {
    for (final name in ['${item.id}.part', '${item.id}.json']) {
      final f = File('${downloadDir.path}/.mbx-part/$name');
      if (await f.exists()) {
        try {
          await f.delete();
        } on Object {
          // best effort
        }
      }
    }
    final path = item.localPath;
    if (item.direction != 'in' || path == null) return;
    if (!_pathInside(path, downloadDir.path)) return;
    final f = File(path);
    if (await f.exists()) {
      try {
        await f.delete();
      } on Object {
        // best effort
      }
    }
  }

  /// Tap-to-download (also used for auto-download). Resumable.
  Future<void> download(String id) {
    return _downloads[id] ??= _download(id).whenComplete(() {
      _downloads.remove(id); // (block body: don't return the future itself)
    });
  }

  Future<void> _download(String id) async {
    final item = await db.itemById(id);
    if (item == null || item.manifest == null) return;
    if (item.state == ItemState.received && item.localPath != null) return;
    _beginTransfer(id);
    try {
      await db.updateItem(
        id,
        const ChatItemsCompanion(
          state: Value(ItemState.downloading),
          error: Value(null),
        ),
      );
      try {
        if (_cancel.contains(id)) throw TransferCancelled();
        final inc = await openFeedItem(
          _space!,
          jsonDecode(item.manifest!) as Map<String, dynamic>,
        );
        await downloadDir.create(recursive: true);
        var lastWrite = 0;
        final f = await receiveFile(
          _client!,
          _space!,
          inc,
          downloadDir,
          cancelled: () => _cancel.contains(id),
          onProgress: (p) {
            final now = _nowMs();
            if (now - lastWrite > 250) {
              lastWrite = now;
              db.updateItem(
                id,
                ChatItemsCompanion(progress: Value(p.done / max(1, p.total))),
              );
            }
          },
        );
        final after = await db.itemById(id);
        if (after?.state == ItemState.deleted) {
          if (_pathInside(f.path, downloadDir.path)) {
            try {
              await f.delete();
            } on Object {
              // best effort
            }
          }
          return;
        }
        await db.updateItem(
          id,
          ChatItemsCompanion(
            state: const Value(ItemState.received),
            progress: const Value(1),
            localPath: Value(f.path),
            error: const Value(null),
          ),
        );
        await _ackOne(id);
      } on TransferCancelled {
        // Leave the .mbx-part in place so the next download resumes.
        await db.updateItem(
          id,
          const ChatItemsCompanion(
            state: Value(ItemState.remote),
            error: Value(null),
          ),
        );
      } on Object catch (e) {
        // 410 item_deleted is gone. 404 is "not visible" or a missing chunk:
        // the message is still there, so do not tombstone it.
        if (e is RelayException && e.status == 410) {
          final fresh = await db.itemById(id) ?? item;
          await _markDeleted(fresh);
        } else {
          await db.updateItem(
            id,
            ChatItemsCompanion(
              state: const Value(ItemState.remote),
              error: Value(_errText(e)),
            ),
          );
        }
        rethrow;
      }
    } finally {
      _endTransfer(id);
    }
  }

  Future<void> _runRx() async {
    var backoff = 1;
    while (_running) {
      try {
        _setStatus(RelayConn.connecting);
        // Subscribe first, then read the feed. The other order drops a commit
        // that lands in the gap: the hub has no subscriber, and nothing polls.
        final events = await _client!.events();
        _setStatus(RelayConn.online);
        backoff = 1;
        final done = Completer<void>();
        _wsSub = events.listen(
          (e) {
            final t = e['t'];
            if (t == 'hello' || t == 'new' || t == 'deleted') {
              unawaited(syncOnce().catchError((_) => 0));
            } else if (t == 'ping') {
              unawaited(_retryAcks());
            }
          },
          onError: (Object _) {
            if (!done.isCompleted) done.complete();
          },
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
          cancelOnError: true,
        );
        await syncOnce();
        await Future.any([done.future, _rxStop!.future]);
        await _wsSub?.cancel();
        _wsSub = null;
      } on Object catch (e) {
        await _wsSub?.cancel();
        _wsSub = null;
        if (!_running) break;
        // WS blocked (proxy/CDN) or relay down: long-poll, then retry WS.
        try {
          await syncOnce(wait: longPollWait);
          backoff = 1;
          continue;
        } on Object catch (e2) {
          _setStatus(RelayConn.offline, error: _errText(e2));
        }
        if (e is RelayException && e.status == 401) {
          _setStatus(RelayConn.offline, error: _errText(e));
        }
        await Future.any([
          Future<void>.delayed(Duration(seconds: backoff)),
          _rxStop!.future,
        ]);
        backoff = min(60, backoff * 2);
      }
    }
  }

  void start() {
    if (_running || account == null) return;
    _running = true;
    _rxStop = Completer<void>();
    _outboxLoop = _runOutbox();
    _rxLoop = _runRx();
    unawaited(_startLan());
    unawaited(_syncForeground());
  }

  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    unawaited(_syncForeground());
    _rxStop?.complete();
    _kickOutbox();
    await _lan?.stop();
    _lan = null;
    lanNow = const {};
    await setMulticastLock(false);
    await _wsSub?.cancel();
    _wsSub = null;
    await Future.wait([?_outboxLoop, ?_rxLoop].map((f) => f.catchError((_) {})))
        .timeout(const Duration(seconds: 5), onTimeout: () => []);
    _setStatus(RelayConn.none);
  }

  /// Send everything due now (tests / pull-to-refresh).
  Future<void> flushOutbox() async {
    while (true) {
      final next = await db.nextOutbox(_nowMs());
      if (next == null) return;
      await _sendOne(next);
    }
  }

  Future<void> dispose() async {
    await stop();
    _client?.close();
    await _statusCtl.close();
    await _lanCtl.close();
  }

  Future<void> _startLan() async {
    final space = _space;
    final a = account;
    if (!_running || space == null || a == null) return;
    final lan = LanService(
      identity: space.identity,
      spaceId: a.spaceId,
      alias: () => account?.alias ?? a.alias,
      directory: Directory('${dataDir.path}/lan'),
      pkFor: _pairedPk,
      onCommitted: _onLanCommit,
    );
    lan.onChanged = _publishLan;
    try {
      await setMulticastLock(true);
      await lan.start();
      if (!_running) {
        await lan.stop();
        await setMulticastLock(false);
        return;
      }
      _lan = lan;
      if (lanManual.isNotEmpty) {
        lan.manualHosts.addAll(lanManual.split(',').where((s) => s.isNotEmpty));
      }
      _publishLan();
    } on Object {
      await lan.stop();
      await setMulticastLock(false);
    }
  }

  void _publishLan() {
    lanNow = _lan?.live().keys.toSet() ?? const {};
    if (!_lanCtl.isClosed) _lanCtl.add(lanNow);
  }

  Future<Uint8List?> _pairedPk(String id) async {
    final row = await (db.select(
      db.peers,
    )..where((t) => t.deviceId.equals(id))).getSingleOrNull();
    if (row == null || row.isSelf || row.revoked) return null;
    final raw = row.pk;
    if (raw == null || raw.isEmpty) return null;
    try {
      final pk = b64uDecode(raw);
      if (DeviceIdentity.deviceIdOf(pk) != id) return null;
      return pk;
    } on Object {
      return null;
    }
  }

  /// Null: send through the relay. Empty: wait, LAN-only and nobody is here.
  Future<List<LanSight>?> _lanRecipients() async {
    final lan = _lan;
    if (lan == null) return null;
    final rows = await (db.select(
      db.peers,
    )..where((t) => t.isSelf.equals(false) & t.revoked.equals(false))).get();
    final live = lan.live();
    final ids = lanTargets(
      mode: LanMode.parse(lanMode),
      otherPeers: [for (final p in rows) p.deviceId],
      live: {for (final e in live.entries) e.key: e.value.seen},
      now: DateTime.now(),
    );
    if (ids == null) return null;
    return [
      for (final id in ids)
        if (live[id] != null) live[id]!,
    ];
  }

  Future<SendResult> _sendOverLan(
    ChatItem item,
    OutboxData ob,
    List<LanSight> to,
  ) async {
    final space = _space;
    if (space == null || to.isEmpty) {
      throw StateError('LAN send without a peer');
    }
    SendResult? last;
    for (var i = 0; i < to.length; i++) {
      final sight = to[i];
      final client = LanClient(
        sight.address,
        sight.port,
        identity: space.identity,
      );
      try {
        final lastPeer = i == to.length - 1;
        if (item.kind == 'text') {
          last = await sendText(
            client,
            space,
            item.body ?? '',
            itemId: item.id,
            cancelled: () => _cancel.contains(item.id),
          );
        } else {
          final state = File('${dataDir.path}/outbox/${item.id}.json');
          var lastWrite = 0;
          last = await sendFile(
            client,
            space,
            File(ob.sourcePath ?? item.localPath!),
            stateFile: state,
            itemId: item.id,
            chunkSize: chunkSize,
            deleteState: lastPeer,
            cancelled: () => _cancel.contains(item.id),
            onProgress: (p) {
              final now = _nowMs();
              if (now - lastWrite > 250 || p.done == p.total) {
                lastWrite = now;
                db.updateItem(
                  item.id,
                  ChatItemsCompanion(progress: Value(p.done / max(1, p.total))),
                );
              }
            },
          );
        }
      } finally {
        client.close();
      }
    }
    return last!;
  }

  Future<void> _onLanCommit(LanCommitted d) async {
    final space = _space;
    if (space == null || d.senderId == account?.deviceId) return;
    if (await db.itemById(d.itemId) != null) return;
    final opened = await openFeedItem(space, {
      'item_id': d.itemId,
      'sender': d.senderId,
      'state': 'committed',
      'seq': 0,
      'meta': d.metaB64,
      'chunk_count': d.chunkCount,
      'chunk_size': d.chunkSize,
      'cipher_size': d.cipherSize,
    });
    String? path;
    if (opened.kind != 'text') {
      final file = await materializeLanFile(space, d, opened, downloadDir);
      path = file.path;
    }
    final created = ((opened.meta!['created_at'] as num?)?.toInt() ?? 0) * 1000;
    await db
        .into(db.chatItems)
        .insert(
          ChatItemsCompanion.insert(
            id: d.itemId,
            direction: 'in',
            senderId: d.senderId,
            kind: opened.kind,
            body: Value(opened.text),
            fileName: Value(opened.name),
            size: Value(opened.size),
            sha256: Value(opened.meta!['sha256'] as String?),
            localPath: Value(path),
            transport: const Value('lan'),
            state: ItemState.received,
            progress: const Value(1),
            createdAt: created > 0 ? created : _nowMs(),
            receivedAt: Value(_nowMs()),
          ),
          mode: InsertMode.insertOrIgnore,
        );
  }
}

String kindForName(String name) {
  final n = name.toLowerCase();
  if (RegExp(r'\.(jpe?g|png|gif|webp|heic)$').hasMatch(n)) return 'image';
  if (RegExp(r'\.(mp4|mkv|mov|webm|avi)$').hasMatch(n)) return 'video';
  if (RegExp(r'\.(mp3|ogg|opus|m4a|flac|wav)$').hasMatch(n)) return 'audio';
  return 'file';
}

String? _emptyToNull(String? s) =>
    s == null || s.trim().isEmpty ? null : s.trim();

String _kvTheme(String? raw) {
  for (final v in const ['light', 'dark', 'system']) {
    if (raw == v) return v;
  }
  return 'system';
}

/// True when [path] is a file inside [dir], not [dir] itself.
///
/// `/` and `\` count as the same separator. [ignoreCase] follows the Windows
/// filesystem; keep it false on Linux and Android.
bool pathContainedIn(String path, String dir, {bool ignoreCase = false}) {
  final file = _normFsPath(path, ignoreCase);
  final root = _normFsPath(dir, ignoreCase);
  if (file == root) return false;
  final prefix = root.endsWith('/') ? root : '$root/';
  return file.startsWith(prefix);
}

String _normFsPath(String p, bool ignoreCase) {
  var s = p.replaceAll(r'\', '/');
  if (ignoreCase) s = s.toLowerCase();
  while (s.length > 1 && s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

bool _pathInside(String path, String dir) => pathContainedIn(
  File(path).absolute.path,
  Directory(dir).absolute.path,
  ignoreCase: Platform.isWindows,
);

int _nowMs() => DateTime.now().millisecondsSinceEpoch;
String _errText(Object e) => switch (e) {
  RelayException(:final status, :final code) => 'relay $status $code',
  SocketException(:final message) => 'network: $message',
  TimeoutException() => 'timeout',
  _ => e.toString().split('\n').first,
};
