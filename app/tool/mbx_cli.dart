// Dev CLI for MBX v1 against a relay (PLAN P2). Pure Dart, no Flutter.
//
//   dart run tool/mbx_cli.dart --home DIR <command> [options]
//
// Commands:
//   init --relay URL --bootstrap TOKEN [--alias NAME]   create a space (first device)
//   invite                                               print an lsbox://join link (contains K_space!)
//   join LINK [--alias NAME]                             join a space via link
//   devices                                              list devices
//   send-text TEXT [--to all|DEVICE_ID]
//   send-file PATH [--to ...] [--chunk-size BYTES] [--stop-after-chunks N]
//   sync [--out DIR] [--wait SECONDS] [--follow] [--stop-after-chunks N]
//   whoami
//
// State lives in <home>/state.json (mode 0600). It holds secrets: K_space and
// the device seed. Never commit or share it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:selfbox/crypto/mbx_crypto.dart';
import 'package:selfbox/protocol/codec.dart';
import 'package:selfbox/protocol/pairing.dart';
import 'package:selfbox/relay/relay_client.dart';
import 'package:selfbox/transfer/mbx_transfer.dart';

class Args {
  Args(List<String> argv) {
    for (var i = 0; i < argv.length; i++) {
      final a = argv[i];
      if (a.startsWith('--')) {
        final eq = a.indexOf('=');
        if (eq > 0) {
          opts[a.substring(2, eq)] = a.substring(eq + 1);
        } else if (_flags.contains(a.substring(2))) {
          opts[a.substring(2)] = 'true';
        } else {
          if (i + 1 >= argv.length) die('missing value for $a');
          opts[a.substring(2)] = argv[++i];
        }
      } else {
        pos.add(a);
      }
    }
  }
  static const _flags = {'follow', 'help'};
  final opts = <String, String>{};
  final pos = <String>[];
  String? opt(String k) => opts[k];
  int? optInt(String k) => opts[k] == null ? null : int.parse(opts[k]!);
}

Never die(String msg, [int code = 2]) {
  stderr.writeln('mbx: $msg');
  exit(code);
}

void log(String msg) => stderr.writeln(msg);

class CliState {
  CliState(this.dir);
  final Directory dir;
  File get file => File('${dir.path}/state.json');
  Map<String, dynamic> data = {};

  Future<void> load() async {
    if (!await file.exists()) die('no state in ${dir.path}; run init or join');
    data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
  }

  Future<void> save() async {
    await dir.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
    if (!Platform.isWindows) {
      await Process.run('chmod', ['600', tmp.path]);
    }
    await tmp.rename(file.path);
  }

  Future<SpaceContext> space() async => SpaceContext(
    kSpace: b64uDecode(data['k_space'] as String),
    spaceId: data['space_id'] as String,
    identity: await DeviceIdentity.fromSeed(
      b64uDecode(data['device_seed'] as String),
    ),
  );

  Uri get relay => Uri.parse(data['relay_url'] as String);

  /// Relay client with the cached bearer token (saves an auth round trip and
  /// keeps the CLI under the relay's auth rate limit).
  Future<RelayClient> client() async {
    final c = RelayClient(relay, identity: (await space()).identity);
    final t = data['token'] as String?;
    final exp = data['token_exp'] as int?;
    if (t != null && exp != null) {
      c.restoreSession(t, DateTime.fromMillisecondsSinceEpoch(exp * 1000));
    }
    return c;
  }

  Future<void> done(RelayClient c) async {
    final sess = c.session;
    if (sess != null && sess.$1 != data['token']) {
      data['token'] = sess.$1;
      data['token_exp'] = sess.$2.millisecondsSinceEpoch ~/ 1000;
      await save();
    }
    c.close();
  }

  int get cursor => (data['cursor'] as int?) ?? 0;
  set cursor(int v) => data['cursor'] = v;
}

Future<Uint8List> encProfile(
  Uint8List kSpace,
  String deviceId,
  String alias,
) async => sealEnvelope(await deriveProfileKey(kSpace), profileAad(deviceId), {
  'alias': alias,
  'deviceType': 'cli',
  'model': Platform.operatingSystem,
});

List<String>? parseTo(String? to) =>
    to == null || to == 'all' ? null : to.split(',');

String fmtBytes(int n) =>
    n >= 1 << 20 ? '${(n / (1 << 20)).toStringAsFixed(1)} MiB' : '$n B';

Future<void> main(List<String> argv) async {
  final a = Args(argv);
  if (a.pos.isEmpty || a.opts.containsKey('help')) {
    stdout.writeln(
      File.fromUri(Platform.script).existsSync()
          ? File.fromUri(Platform.script)
                .readAsLinesSync()
                .takeWhile((l) => l.startsWith('//'))
                .map((l) => l.replaceFirst(RegExp(r'^// ?'), ''))
                .join('\n')
          : 'usage: mbx --home DIR <init|invite|join|devices|send-text|send-file|sync|whoami>',
    );
    return;
  }
  final home = Directory(
    a.opt('home') ?? '${Platform.environment['HOME'] ?? '.'}/.mbx-cli',
  );
  final st = CliState(home);
  final cmd = a.pos.first;
  final args = a.pos.skip(1).toList();
  try {
    switch (cmd) {
      case 'init':
        await cmdInit(st, a);
      case 'join':
        if (args.isEmpty) die('join needs a link');
        await cmdJoin(st, a, args.first);
      case 'invite':
        await cmdInvite(st, a);
      case 'whoami':
        await st.load();
        final s = await st.space();
        stdout.writeln(
          'device ${s.identity.deviceId}  space ${s.spaceId}  relay ${st.relay}',
        );
      case 'devices':
        await st.load();
        final c = await st.client();
        for (final d in await c.devices()) {
          stdout.writeln(
            '${d['device_id']}  ${d['revoked'] == true ? 'revoked' : 'active'}',
          );
        }
        await st.done(c);
      case 'send-text':
        if (args.isEmpty) die('send-text needs TEXT');
        await st.load();
        final s = await st.space();
        final c = await st.client();
        final text = args.join(' ');
        try {
          final r = await sendText(c, s, text, to: parseTo(a.opt('to')));
          stdout.writeln('sent text item ${r.itemId} seq ${r.seq}');
          await st.done(c);
        } on TextTooLarge {
          await st.done(c);
          final dir = await Directory.systemTemp.createTemp('mbx-text-');
          final f = File('${dir.path}/message.txt');
          await f.writeAsString(text);
          try {
            await cmdSendFile(st, a, f);
          } finally {
            await dir.delete(recursive: true);
          }
        }
      case 'send-file':
        if (args.isEmpty) die('send-file needs PATH');
        await cmdSendFile(st, a, File(args.first));
      case 'sync':
        await cmdSync(st, a);
      default:
        die('unknown command $cmd');
    }
  } on RelayException catch (e) {
    die('relay error: ${e.status} ${e.code} ${e.message}', 1);
  } on SimulatedCrash {
    log('simulated crash (--stop-after-chunks)');
    exit(3);
  }
}

Future<void> cmdInit(CliState st, Args a) async {
  if (await st.file.exists()) die('state already exists in ${st.dir.path}');
  final relay = a.opt('relay') ?? die('--relay URL required');
  final boot = a.opt('bootstrap') ?? die('--bootstrap TOKEN required');
  final alias = a.opt('alias') ?? 'cli-${Platform.localHostname}';
  final kSpace = randomBytes(32);
  final spaceId = await deriveSpaceId(kSpace);
  final id = await DeviceIdentity.generate();
  final c = RelayClient(Uri.parse(relay));
  await c.createSpace(
    bootstrapToken: boot,
    spaceId: spaceId,
    devicePk: id.publicKey,
    encProfile: await encProfile(kSpace, id.deviceId, alias),
  );
  await st.done(c);
  st.data = {
    'v': 1,
    'relay_url': relay,
    'space_id': spaceId,
    'k_space': b64uEncode(kSpace),
    'device_seed': b64uEncode(id.seed),
    'device_id': id.deviceId,
    'alias': alias,
    'cursor': 0,
  };
  await st.save();
  stdout.writeln('created space $spaceId, device ${id.deviceId}');
}

Future<void> cmdInvite(CliState st, Args a) async {
  await st.load();
  final s = await st.space();
  final c = await st.client();
  final tok = await c.createInvite();
  await st.done(c);
  stdout.writeln(
    PairingLink(
      spaceId: s.spaceId,
      kSpace: s.kSpace,
      deviceId: s.identity.deviceId,
      devicePk: s.identity.publicKey,
      alias: st.data['alias'] as String?,
      relayUrl: st.relay.toString(),
      inviteToken: tok,
    ).toUri(),
  );
}

Future<void> cmdJoin(CliState st, Args a, String link) async {
  if (await st.file.exists()) die('state already exists in ${st.dir.path}');
  final p = PairingLink.parse(link);
  if (!p.hasRelay) {
    die('link has no relay URL / invite (LAN-only pairing is P4)');
  }
  if (await deriveSpaceId(p.kSpace) != p.spaceId) {
    die('link is corrupt: space_id does not match K_space');
  }
  final alias = a.opt('alias') ?? 'cli-${Platform.localHostname}';
  final id = await DeviceIdentity.generate();
  final c = RelayClient(Uri.parse(p.relayUrl!));
  await c.joinDevice(
    spaceId: p.spaceId,
    inviteToken: p.inviteToken!,
    devicePk: id.publicKey,
    encProfile: await encProfile(p.kSpace, id.deviceId, alias),
  );
  await st.done(c);
  st.data = {
    'v': 1,
    'relay_url': p.relayUrl,
    'space_id': p.spaceId,
    'k_space': b64uEncode(p.kSpace),
    'device_seed': b64uEncode(id.seed),
    'device_id': id.deviceId,
    'alias': alias,
    'cursor': 0,
    'peers': {
      p.deviceId: {'pk': b64uEncode(p.devicePk), 'alias': p.alias},
    },
  };
  await st.save();
  stdout.writeln('joined space ${p.spaceId} as device ${id.deviceId}');
}

Future<void> cmdSendFile(CliState st, Args a, File f) async {
  if (!await f.exists()) die('no such file ${f.path}');
  await st.load();
  final s = await st.space();
  final c = await st.client();
  final key = hexEncode(sha256Bytes(utf8Bytes(f.absolute.path)))
      .substring(0, 16);
  final stateFile = File('${st.dir.path}/outbox/$key.json');
  if (await stateFile.exists()) log('found unfinished upload, resuming');
  final sw = Stopwatch()..start();
  var lastPct = -1;
  final r = await sendFile(
    c,
    s,
    f,
    stateFile: stateFile,
    to: parseTo(a.opt('to')),
    chunkSize: a.optInt('chunk-size') ?? 1 << 20,
    stopAfterChunks: a.optInt('stop-after-chunks'),
    onProgress: (p) {
      if (p.done == p.presentAtStart && p.presentAtStart > 0 && lastPct < 0) {
        log('resume: ${p.presentAtStart}/${p.total} chunks already on relay');
      }
      final pct = p.done * 100 ~/ p.total;
      if (pct ~/ 10 != lastPct ~/ 10) {
        log('upload $pct% (${p.done}/${p.total})');
      }
      lastPct = pct;
    },
  );
  await st.done(c);
  final size = await f.length();
  final secs = sw.elapsedMilliseconds / 1000;
  stdout.writeln(
    'sent file item ${r.itemId} seq ${r.seq} ${fmtBytes(size)} in '
    '${secs.toStringAsFixed(1)} s (resumed ${r.resumedChunks}/${r.total} chunks)',
  );
}

Future<void> cmdSync(CliState st, Args a) async {
  await st.load();
  final s = await st.space();
  final c = await st.client();
  final out = Directory(a.opt('out') ?? '${st.dir.path}/inbox');
  await out.create(recursive: true);
  final wait = a.optInt('wait') ?? 0;
  final follow = a.opts.containsKey('follow');
  final stopAfter = a.optInt('stop-after-chunks');

  Future<int> drain() async {
    var n = 0;
    while (true) {
      final page = await c.feed(after: st.cursor, wait: n == 0 ? wait : 0);
      if (page.items.isEmpty) return n;
      for (final j in page.items) {
        final item = await openFeedItem(s, j);
        final mine = item.sender == s.identity.deviceId;
        if (item.deleted) {
          stdout.writeln('DELETED seq=${item.seq} item=${item.itemId}');
        } else if (mine) {
          // own items (multi-device history) are already local
        } else if (item.kind == 'text') {
          stdout.writeln(
            'TEXT seq=${item.seq} from=${item.sender}: ${item.text}',
          );
          await c.ack(item.itemId);
        } else {
          log('downloading ${item.name} (${fmtBytes(item.size)})');
          final sw = Stopwatch()..start();
          var lastPct = -1;
          final f = await receiveFile(
            c,
            s,
            item,
            out,
            stopAfterChunks: stopAfter,
            onProgress: (p) {
              if (lastPct < 0 && p.presentAtStart > 0) {
                log(
                  'resume: ${p.presentAtStart}/${p.total} chunks already downloaded',
                );
              }
              final pct = p.done * 100 ~/ p.total;
              if (pct ~/ 10 != lastPct ~/ 10) {
                log('download $pct%');
              }
              lastPct = pct;
            },
          );
          await c.ack(item.itemId);
          stdout.writeln(
            'FILE seq=${item.seq} from=${item.sender}: ${f.path} '
            '${fmtBytes(item.size)} sha256 OK '
            '(${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s)',
          );
        }
        st.cursor = item.seq;
        await st.save();
        n++;
      }
    }
  }

  await drain();
  if (follow) {
    log('following (WebSocket, Ctrl-C to stop)');
    while (true) {
      try {
        final events = await c.events();
        await for (final e in events) {
          if (e['t'] == 'new' || e['t'] == 'deleted') await drain();
        }
      } on Object catch (e) {
        log('ws: $e; falling back to long-poll');
        await drain();
        final page = await c.feed(after: st.cursor, wait: 25);
        if (page.items.isNotEmpty) await drain();
      }
    }
  }
  await st.done(c);
}
