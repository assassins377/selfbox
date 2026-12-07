// App core (SyncEngine) <-> CLI (tool/mbx_cli.dart, compiled) through a real
// relayd. Skipped when relayd is not built.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:selfbox/core/secret_store.dart';
import 'package:selfbox/core/sync_engine.dart';
import 'package:selfbox/data/app_database.dart';
import 'package:selfbox/relay/proxy.dart';
import 'package:selfbox/transfer/mbx_transfer.dart';

import '../support/relayd_harness.dart';

Future<String> _cliPath(Directory tmp) async {
  final env = Platform.environment['MBX'];
  if (env != null && File(env).existsSync()) return env;
  final out = '${tmp.path}/mbx';
  final r = await Process.run('dart', [
    'compile',
    'exe',
    'tool/mbx_cli.dart',
    '-o',
    out,
  ]);
  if (r.exitCode != 0) throw StateError('compile mbx: ${r.stderr}');
  return out;
}

Future<T> _eventually<T>(
  Future<T?> Function() f, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final end = DateTime.now().add(timeout);
  while (true) {
    final v = await f();
    if (v != null) return v;
    if (DateTime.now().isAfter(end)) throw StateError('timeout');
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final relayd = relaydPath();
  late RelaydHarness relay;
  late Directory tmp;
  late String cli;

  setUpAll(() async {
    if (relayd == null) return;
    relay = await RelaydHarness.start(relayd);
    tmp = await Directory.systemTemp.createTemp('selfbox-engine');
    cli = await _cliPath(tmp);
  });
  tearDownAll(() async {
    if (relayd == null) return;
    await relay.stop();
    await tmp.delete(recursive: true);
  });

  SyncEngine newEngine(String name, {int autoLimit = 25 << 20}) => SyncEngine(
    db: AppDatabase(NativeDatabase.memory()),
    secrets: MemorySecretStore(),
    dataDir: Directory('${tmp.path}/$name/data'),
    downloadDir: Directory('${tmp.path}/$name/dl'),
    autoDownloadLimit: autoLimit,
    chunkSize: 256 * 1024,
    longPollWait: 2,
  );

  Future<ProcessResult> mbx(List<String> args) async {
    final r = await Process.run(cli, ['--home', '${tmp.path}/cli', ...args]);
    if (r.exitCode != 0) fail('mbx ${args.first}: ${r.stderr}');
    return r;
  }

  File randomFile(String name, int size) {
    final f = File('${tmp.path}/$name');
    final rnd = Random(size);
    f.writeAsBytesSync(List.generate(size, (_) => rnd.nextInt(256)));
    return f;
  }

  test(
    'app creates space, CLI joins; text + files both ways; WS live sync',
    () async {
      final app = newEngine('app', autoLimit: 1 << 20);
      await app.createSpace(
        relayUrl: relay.url, // default /mbx/v1 prefix appended
        bootstrapToken: relay.bootstrap,
        alias: 'phone',
      );
      final link = await app.invite();
      expect(link, startsWith('lsbox://'));
      await mbx(['join', link, '--alias', 'laptop-cli']);

      final devs = await app.devices();
      expect(devs.map((d) => d.alias), containsAll(['phone', 'laptop-cli']));
      expect(devs.where((d) => d.isSelf).single.alias, 'phone');

      // CLI -> app: text + small file (auto) + big file (tap-to-download)
      await mbx(['send-text', 'привет из CLI']);
      final small = randomFile('small.bin', 300 * 1024);
      final big = randomFile('big.bin', 3 * 1024 * 1024 + 7);
      await mbx(['send-file', small.path]);
      await mbx(['send-file', big.path]);
      expect(await app.syncOnce(), 3);
      final items = await app.db.watchThread('all').first;
      final text = items.firstWhere((i) => i.kind == 'text');
      expect(text.body, 'привет из CLI');
      expect(text.state, ItemState.received);
      final smallItem = await _eventually(() async {
        final i = (await app.db.watchThread('all').first).firstWhere(
          (i) => i.fileName == 'small.bin',
        );
        return i.state == ItemState.received ? i : null;
      });
      expect(
        await sha256File(smallItem.localPath!),
        await sha256File(small.path),
      );
      final bigItem = items.firstWhere((i) => i.fileName == 'big.bin');
      expect(bigItem.state, ItemState.remote, reason: 'over auto limit');
      await app.download(bigItem.id);
      final bigDone = (await app.db.itemById(bigItem.id))!;
      expect(bigDone.state, ItemState.received);
      expect(await sha256File(bigDone.localPath!), await sha256File(big.path));

      // app -> CLI: text + file through the outbox
      final out = randomFile('from-app.bin', 700 * 1024);
      final tId = await app.queueText('hello from app');
      final fId = await app.queueFile(out.path);
      await app.flushOutbox();
      expect((await app.db.itemById(tId))!.state, ItemState.sent);
      final f = (await app.db.itemById(fId))!;
      expect(f.state, ItemState.sent);
      expect(f.progress, 1.0);
      final r = await mbx(['sync', '--out', '${tmp.path}/cli-in']);
      final so = r.stdout as String;
      expect(so, contains('TEXT'));
      expect(so, contains('hello from app'));
      expect(so, contains('from-app.bin'));
      expect(
        await sha256File('${tmp.path}/cli-in/from-app.bin'),
        await sha256File(out.path),
      );

      // own items coming back in the feed are not duplicated
      await app.syncOnce();
      final all = await app.db.watchThread('all').first;
      expect(all.where((i) => i.id == tId).length, 1);

      // live: WebSocket wakes the receive loop
      app.start();
      await mbx(['send-text', 'live!']);
      await _eventually(() async {
        final l = await app.db.watchThread('all').first;
        return l.any((i) => i.body == 'live!') ? true : null;
      });
      expect(app.status.conn, RelayConn.online);
      await app.dispose();
    },
    skip: relayd == null ? 'relayd not built' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'outbox survives an offline relay and retries; restart recovery',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      final secrets = MemorySecretStore();
      final a = SyncEngine(
        db: db,
        secrets: secrets,
        dataDir: Directory('${tmp.path}/a2/data'),
        downloadDir: Directory('${tmp.path}/a2/dl'),
      );
      await a.createSpace(
        relayUrl: relay.url,
        bootstrapToken: (await Process.run(
          relayd!,
          ['bootstrap-token'],
          environment: {'RELAY_DATA_DIR': '${relay.dir.path}/relay'},
        )).stdout.toString().trim(),
        alias: 'a',
      );
      // Point at a dead relay: item stays queued with an error.
      final good = a.account!.relayUrl;
      await a.updateSettings(relayUrl: 'http://127.0.0.1:1');
      final id = await a.queueText('offline msg');
      await a.flushOutbox();
      var it = (await db.itemById(id))!;
      expect(it.state, ItemState.queued);
      expect(it.error, isNotNull);
      // Simulate a crash mid-upload, then "restart" from the same secrets.
      await db.updateItem(
        id,
        const ChatItemsCompanion(state: Value(ItemState.uploading)),
      );
      await a.updateSettings(relayUrl: good);
      await a.dispose();
      final b = SyncEngine(
        db: db,
        secrets: secrets,
        dataDir: Directory('${tmp.path}/a2/data'),
        downloadDir: Directory('${tmp.path}/a2/dl'),
      );
      await b.load();
      expect((await db.itemById(id))!.state, ItemState.queued);
      await b.retry(id);
      await b.flushOutbox();
      it = (await db.itemById(id))!;
      expect(it.state, ItemState.sent);
      expect(it.relaySeq, isNotNull);
      await b.dispose();
    },
    skip: relayd == null ? 'relayd not built' : false,
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test(
    'two app engines via SOCKS5 proxy (create, join, text + file)',
    () async {
      final socks = await TestSocks5.start();
      final proxy = 'socks5://127.0.0.1:${socks.port}';
      final boot = (await Process.run(
        relayd!,
        ['bootstrap-token'],
        environment: {'RELAY_DATA_DIR': '${relay.dir.path}/relay'},
      )).stdout.toString().trim();
      final a = newEngine('pa');
      final b = newEngine('pb');
      await a.createSpace(
        relayUrl: relay.url,
        bootstrapToken: boot,
        alias: 'A',
        proxy: proxy,
      );
      await b.join(link: await a.invite(), alias: 'B', proxy: proxy);
      final f = randomFile('p.bin', 600 * 1024);
      await a.queueText('via socks');
      await a.queueFile(f.path);
      await a.flushOutbox();
      expect(await b.syncOnce(), 2);
      final got = await _eventually(() async {
        final l = await b.db.watchThread('all').first;
        final x = l.where(
          (i) => i.fileName == 'p.bin' && i.state == ItemState.received,
        );
        return x.isEmpty ? null : x.first;
      });
      expect(await sha256File(got.localPath!), await sha256File(f.path));
      expect(socks.connections, greaterThan(0));
      // WS through the proxy as well
      b.start();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await a.queueText('ws via socks');
      await a.flushOutbox();
      await _eventually(() async {
        final l = await b.db.watchThread('all').first;
        return l.any((i) => i.body == 'ws via socks') ? true : null;
      });
      await a.dispose();
      await b.dispose();
      await socks.close();
    },
    skip: relayd == null ? 'relayd not built' : false,
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test('proxy config parsing', () {
    expect(ProxyConfig.parse(''), isNull);
    expect(
      ProxyConfig.parse('socks5://127.0.0.1:1080').toString(),
      'socks5://127.0.0.1:1080',
    );
    expect(ProxyConfig.parse('http://p:3128')!.scheme, 'http');
    expect(() => ProxyConfig.parse('ftp://x:1'), throwsFormatException);
    expect(() => ProxyConfig.parse('socks5://x'), throwsFormatException);
  });

  test('secret store file is 0600', () async {
    final d = await Directory.systemTemp.createTemp('sec');
    await FileSecretStore(File('${d.path}/s.json')).write('k', 'v');
    final mode = (await File('${d.path}/s.json').stat()).mode & 0x1ff;
    expect(mode, 0x180);
    await d.delete(recursive: true);
  }, skip: Platform.isWindows);

  test('secret store round-trips', () async {
    final d = await Directory.systemTemp.createTemp('sec');
    final s = FileSecretStore(File('${d.path}/s.json'));
    await s.write('k', 'v');
    expect(await s.read('k'), 'v');
    await s.delete('k');
    expect(await s.read('k'), isNull);
    expect(jsonDecode(await File('${d.path}/s.json').readAsString()), isEmpty);
    await d.delete(recursive: true);
  });
}
