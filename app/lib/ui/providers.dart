import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/sync_engine.dart';
import '../data/app_database.dart';

/// Overridden in main() / tests with an initialized engine.
final engineProvider = Provider<SyncEngine>(
  (ref) => throw UnimplementedError('engineProvider must be overridden'),
);

/// Bumped whenever the account changes (create / join / leave / settings).
class AccountTick extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

final accountTickProvider = NotifierProvider<AccountTick, int>(AccountTick.new);

/// Current account (null = onboarding).
final accountProvider = Provider<Account?>((ref) {
  ref.watch(accountTickProvider);
  return ref.watch(engineProvider).account;
});

final threadProvider = StreamProvider.family<List<ChatItem>, String>(
  (ref, id) => ref.watch(engineProvider).db.watchThread(id),
);

/// Devices that answered a LAN hello (or a manual address probe).
final lanOnlineProvider = StreamProvider<Set<String>>((ref) async* {
  final e = ref.watch(engineProvider);
  yield e.lanNow;
  yield* e.lanOnline;
});

final statusProvider = StreamProvider<EngineStatus>((ref) async* {
  final e = ref.watch(engineProvider);
  yield e.status;
  yield* e.statusStream;
});

/// device_id -> alias.
final peerNamesProvider = StreamProvider<Map<String, String>>((ref) {
  final db = ref.watch(engineProvider).db;
  return db
      .select(db.peers)
      .watch()
      .map(
        (l) => {
          for (final p in l)
            if (p.alias != null) p.deviceId: p.alias!,
        },
      );
});

/// Open chat. null = the chat list (phone) / "All devices" (desktop).
class SelectedThread extends Notifier<String?> {
  @override
  String? build() => null;
  void select(String? id) => state = id;
}

final selectedThreadProvider = NotifierProvider<SelectedThread, String?>(
  SelectedThread.new,
);

/// Text of the chat-list search field.
class SearchQuery extends Notifier<String> {
  @override
  String build() => '';
  void set(String q) => state = q;
}

final searchQueryProvider = NotifierProvider<SearchQuery, String>(
  SearchQuery.new,
);

/// Timestamp (ms) up to which incoming messages of a chat count as read.
class ReadMark extends Notifier<int> {
  static const _key = 'read.all';

  @override
  int build() {
    _load();
    // 0, not "now": a mark of now makes markRead a no-op, and the async load
    // then restores an older mark while the open chat does not mark again.
    return 0;
  }

  Future<void> _load() async {
    try {
      final v = await ref.read(engineProvider).db.getKv(_key);
      final n = int.tryParse(v ?? '');
      if (n != null && n > state) state = n;
    } on Object {
      // closed database in tests: keep the default
    }
  }

  void markRead(int ms) {
    if (ms <= state) return;
    state = ms;
    ref.read(engineProvider).db.setKv(_key, '$ms').ignore();
  }
}

final readMarkProvider = NotifierProvider<ReadMark, int>(ReadMark.new);

/// Unread incoming messages in "All devices".
final unreadProvider = Provider<int>((ref) {
  final mark = ref.watch(readMarkProvider);
  final items = ref.watch(threadProvider('all')).value ?? const [];
  return items
      .where(
        (i) =>
            i.direction == 'in' &&
            i.state != ItemState.deleted &&
            i.activityAt > mark,
      )
      .length;
});
