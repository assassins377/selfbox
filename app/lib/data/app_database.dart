/// Local history and queues (drift / SQLite). Secrets (K_space, device seed,
/// relay token) are NOT stored here — see secret_store.dart.
library;

import 'package:drift/drift.dart';

part 'app_database.g.dart';

/// Chat item states.
abstract final class ItemState {
  static const queued = 'queued'; // outgoing, waiting in outbox
  static const uploading = 'uploading';
  static const sent = 'sent'; // committed on relay
  static const failed = 'failed';
  static const remote = 'remote'; // incoming file, not downloaded yet
  static const downloading = 'downloading';
  static const received = 'received'; // text or downloaded file
  static const deleted = 'deleted';
}

class Peers extends Table {
  TextColumn get deviceId => text()();
  TextColumn get alias => text().nullable()();
  TextColumn get pk => text().nullable()();
  BoolColumn get isSelf => boolean().withDefault(const Constant(false))();
  IntColumn get lastSeen => integer().nullable()();
  BoolColumn get revoked => boolean().withDefault(const Constant(false))();
  @override
  Set<Column> get primaryKey => {deviceId};
}

@TableIndex(name: 'chat_thread_time', columns: {#threadId, #createdAt})
class ChatItems extends Table {
  TextColumn get id => text()(); // = relay item_id
  TextColumn get threadId => text().withDefault(const Constant('all'))();
  TextColumn get direction => text()(); // in | out
  TextColumn get senderId => text()();
  TextColumn get kind => text()(); // text | file | image | video | audio
  TextColumn get body => text().nullable()();
  TextColumn get fileName => text().nullable()();
  IntColumn get size => integer().withDefault(const Constant(0))();
  TextColumn get sha256 => text().nullable()();
  TextColumn get localPath => text().nullable()();
  TextColumn get transport => text().withDefault(const Constant('relay'))();
  IntColumn get relaySeq => integer().nullable().unique()();
  TextColumn get state => text()();
  RealColumn get progress => real().withDefault(const Constant(0))();
  TextColumn get error => text().nullable()();

  /// Relay feed JSON of an incoming file (needed for tap-to-download).
  TextColumn get manifest => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get receivedAt => integer().nullable()();
  @override
  Set<Column> get primaryKey => {id};
}

class Outbox extends Table {
  TextColumn get itemId => text()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  IntColumn get nextRetryAt => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
  TextColumn get sourcePath => text().nullable()();
  @override
  Set<Column> get primaryKey => {itemId};
}

class Kv extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  @override
  Set<Column> get primaryKey => {key};
}

@DriftDatabase(tables: [Peers, ChatItems, Outbox, Kv])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration =>
      MigrationStrategy(onCreate: (m) => m.createAll());

  // ---- kv ----
  Future<String?> getKv(String key) async => (await (select(
    kv,
  )..where((t) => t.key.equals(key))).getSingleOrNull())?.value;

  Future<void> setKv(String key, String? value) async {
    if (value == null) {
      await (delete(kv)..where((t) => t.key.equals(key))).go();
    } else {
      await into(kv).insertOnConflictUpdate(KvData(key: key, value: value));
    }
  }

  // ---- chat ----
  Stream<List<ChatItem>> watchThread(String threadId, {int limit = 500}) =>
      (select(chatItems)
            ..where((t) => t.threadId.equals(threadId))
            ..orderBy([
              (t) => OrderingTerm(
                expression: coalesce([t.receivedAt, t.createdAt]),
                mode: OrderingMode.desc,
              ),
              (t) => OrderingTerm.desc(t.id),
            ])
            ..limit(limit))
          .watch();

  Future<ChatItem?> itemById(String id) =>
      (select(chatItems)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<void> updateItem(String id, ChatItemsCompanion c) =>
      (update(chatItems)..where((t) => t.id.equals(id))).write(c);

  /// Insert a new outgoing item and its outbox entry atomically.
  Future<void> enqueueOutgoing(ChatItemsCompanion item, String? sourcePath) =>
      transaction(() async {
        await into(chatItems).insert(item);
        await into(outbox).insert(
          OutboxCompanion.insert(
            itemId: item.id.value,
            sourcePath: Value(sourcePath),
          ),
        );
      });

  Future<OutboxData?> nextOutbox(int now) =>
      (select(outbox)
            ..where((t) => t.nextRetryAt.isSmallerOrEqualValue(now))
            ..orderBy([(t) => OrderingTerm.asc(t.nextRetryAt)])
            ..limit(1))
          .getSingleOrNull();

  Future<int> outboxCount() async => (await select(outbox).get()).length;

  Future<void> removeOutbox(String id) =>
      (delete(outbox)..where((t) => t.itemId.equals(id))).go();

  Future<void> deferOutbox(String id, int attempts, int nextAt, String err) =>
      (update(outbox)..where((t) => t.itemId.equals(id))).write(
        OutboxCompanion(
          attempts: Value(attempts),
          nextRetryAt: Value(nextAt),
          lastError: Value(err),
        ),
      );

  /// Items stuck in a transient state after a crash go back to a resumable one.
  Future<void> recoverAfterRestart() async {
    await (update(chatItems)..where((t) => t.state.equals(ItemState.uploading)))
        .write(const ChatItemsCompanion(state: Value(ItemState.queued)));
    await (update(chatItems)
          ..where((t) => t.state.equals(ItemState.downloading)))
        .write(const ChatItemsCompanion(state: Value(ItemState.remote)));
  }
}

extension ChatItemActivity on ChatItem {
  /// When this row became visible here. Incoming mail uses [receivedAt] so a
  /// sender clock behind ours still sorts last and counts as unread.
  int get activityAt => receivedAt ?? createdAt;
}
