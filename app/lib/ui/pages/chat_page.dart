import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';

import '../../app_routes.dart';
import '../../core/sync_engine.dart';
import '../../data/app_database.dart';
import '../../l10n/app_localizations.dart';
import '../app_theme.dart';
import '../format.dart';
import '../home_shell.dart';
import '../providers.dart';
import '../widgets/avatar.dart';
import '../widgets/bubble_border.dart';

bool get _isDesktop =>
    Platform.isLinux || Platform.isWindows || Platform.isMacOS;

/// Chat tab. Desktop: only the open chat (the list lives in the sidebar of
/// [HomeShell]). Phone: chat list <-> chat screen.
class ChatPage extends ConsumerWidget {
  const ChatPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wide = MediaQuery.sizeOf(context).width >= kWideLayout;
    final selected = ref.watch(selectedThreadProvider);
    final notifier = ref.read(selectedThreadProvider.notifier);
    if (wide) return ThreadView(threadId: selected ?? 'all');
    if (selected == null) {
      return Scaffold(
        body: SafeArea(
          bottom: false,
          child: ChatListPane(onOpen: notifier.select),
        ),
      );
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) notifier.select(null);
      },
      child: ThreadView(
        threadId: selected,
        onBack: () => notifier.select(null),
      ),
    );
  }
}

String previewOf(AppLocalizations l, ChatItem i) {
  if (i.state == ItemState.deleted) return l.itemDeleted;
  return i.kind == 'text'
      ? (i.body ?? '')
      : '📎 ${i.fileName ?? l.fileGeneric}';
}

String _clock(BuildContext context, int ms) =>
    DateFormat.Hm(Localizations.localeOf(context).toLanguageTag())
        .format(DateTime.fromMillisecondsSinceEpoch(ms));

String _shortTime(BuildContext context, int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final loc = Localizations.localeOf(context).toLanguageTag();
  if (_sameDay(t, now)) return DateFormat.Hm(loc).format(t);
  if (now.difference(t).inDays < 7) return DateFormat.E(loc).format(t);
  return DateFormat('d MMM', loc).format(t);
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

// ---------------------------------------------------------------- chat list

/// Search field + chats (or search results). Used as the desktop sidebar and
/// as the phone's chat list.
class ChatListPane extends ConsumerWidget {
  const ChatListPane({super.key, required this.onOpen, this.menu});

  final ValueChanged<String> onOpen;

  /// Hamburger button (desktop sidebar).
  final Widget? menu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final query = ref.watch(searchQueryProvider).trim().toLowerCase();
    final wide = MediaQuery.sizeOf(context).width >= kWideLayout;
    final selected = ref.watch(selectedThreadProvider) ?? (wide ? 'all' : null);
    final items = ref.watch(threadProvider('all')).value ?? const <ChatItem>[];
    final last = items.isEmpty ? null : items.first;
    final unread = ref.watch(unreadProvider);
    final title = l.threadAll;

    Widget list;
    if (query.isEmpty) {
      list = ListView(
        children: [
          ChatTile(
            key: const Key('thread-all'),
            seed: 'all',
            icon: Icons.devices,
            title: title,
            preview: last == null ? l.threadAllSubtitle : previewOf(l, last),
            time: last == null ? null : _shortTime(context, last.activityAt),
            unread: selected == 'all' && wide ? 0 : unread,
            selected: wide && selected == 'all',
            onTap: () => onOpen('all'),
          ),
        ],
      );
    } else {
      final hits = [
        for (final i in items)
          if (i.state != ItemState.deleted &&
              ((i.body ?? '').toLowerCase().contains(query) ||
                  (i.fileName ?? '').toLowerCase().contains(query)))
            i,
      ];
      list = hits.isEmpty
          ? Center(
              child: Text(
                l.searchNoResults,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            )
          : ListView(
              children: [
                for (final i in hits)
                  ChatTile(
                    key: ValueKey('hit-${i.id}'),
                    seed: i.senderId,
                    name: ref.watch(peerNamesProvider).value?[i.senderId],
                    title:
                        ref.watch(peerNamesProvider).value?[i.senderId] ??
                        title,
                    preview: previewOf(l, i),
                    time: _shortTime(context, i.activityAt),
                    onTap: () {
                      ref.read(searchQueryProvider.notifier).set('');
                      onOpen('all');
                    },
                  ),
              ],
            );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 8, 12, 8),
          child: Row(
            children: [
              if (menu != null) menu! else const SizedBox(width: 6),
              const Expanded(child: _SearchField()),
            ],
          ),
        ),
        const RelayBanner(),
        Expanded(child: list),
      ],
    );
  }
}

class _SearchField extends ConsumerStatefulWidget {
  const _SearchField();

  @override
  ConsumerState<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends ConsumerState<_SearchField> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    ref.listen(searchQueryProvider, (_, q) {
      if (q != _c.text) _c.text = q;
    });
    return SizedBox(
      height: 40,
      child: TextField(
        key: const Key('search'),
        controller: _c,
        onChanged: ref.read(searchQueryProvider.notifier).set,
        decoration: InputDecoration(
          hintText: l.searchHint,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 0),
          prefixIcon: const Icon(Icons.search, size: 20),
          suffixIcon: _c.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () =>
                      ref.read(searchQueryProvider.notifier).set(''),
                ),
          filled: true,
          fillColor: cs.surfaceContainerHigh,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(20),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(20),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(20),
            borderSide: BorderSide(color: cs.primary, width: 1.5),
          ),
        ),
      ),
    );
  }
}

class ChatTile extends StatefulWidget {
  const ChatTile({
    super.key,
    required this.seed,
    required this.title,
    required this.preview,
    required this.onTap,
    this.name,
    this.icon,
    this.time,
    this.unread = 0,
    this.selected = false,
  });

  final String seed;
  final String? name;
  final IconData? icon;
  final String title;
  final String preview;
  final String? time;
  final int unread;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<ChatTile> createState() => _ChatTileState();
}

class _ChatTileState extends State<ChatTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cc = ChatColors.of(context);
    final cs = theme.colorScheme;
    final sel = widget.selected;
    final bg = sel
        ? cc.selected
        : _hover
        ? cs.surfaceContainer
        : cc.sidebar;
    final fg = sel ? cc.onSelected : cs.onSurface;
    final sub = sel ? cc.onSelected : cs.onSurfaceVariant;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          color: bg,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              ColorAvatar(
                seed: widget.seed,
                name: widget.name ?? widget.title,
                icon: widget.icon,
                size: 52,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: fg,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (widget.time != null)
                          Text(
                            widget.time!,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: sub,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: sub,
                            ),
                          ),
                        ),
                        if (widget.unread > 0)
                          Container(
                            key: const Key('unread-badge'),
                            margin: const EdgeInsets.only(left: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            constraints: const BoxConstraints(minWidth: 22),
                            decoration: BoxDecoration(
                              color: sel ? Colors.white : cc.accent,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              widget.unread > 99 ? '99+' : '${widget.unread}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: sel ? cc.selected : Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Relay unavailable" banner (shown only with an account).
class RelayBanner extends ConsumerWidget {
  const RelayBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    if (ref.watch(accountProvider) == null) return const SizedBox.shrink();
    final st = ref.watch(statusProvider).value;
    if (st == null || st.conn != RelayConn.offline) {
      return const SizedBox.shrink();
    }
    final cs = Theme.of(context).colorScheme;
    return Material(
      key: const Key('relay-banner'),
      color: cs.errorContainer,
      child: ListTile(
        dense: true,
        leading: Icon(Icons.cloud_off, color: cs.onErrorContainer),
        title: Text(
          l.relayUnavailable,
          style: TextStyle(color: cs.onErrorContainer),
        ),
        subtitle: st.error == null
            ? null
            : Text(
                st.error!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: cs.onErrorContainer),
              ),
        trailing: TextButton(
          onPressed: () => ref.read(engineProvider).syncOnce().ignore(),
          child: Text(l.retry),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------- thread

final peerCountProvider = StreamProvider<int>((ref) {
  final db = ref.watch(engineProvider).db;
  return (db.select(
    db.peers,
  )..where((p) => p.revoked.equals(false))).watch().map((l) => l.length);
});

class ThreadView extends ConsumerStatefulWidget {
  const ThreadView({super.key, required this.threadId, this.onBack});

  final String threadId;
  final VoidCallback? onBack;

  @override
  ConsumerState<ThreadView> createState() => _ThreadViewState();
}

class _ThreadViewState extends ConsumerState<ThreadView> {
  bool _dragging = false;

  Future<void> _dropped(DropDoneDetails d) async {
    final engine = ref.read(engineProvider);
    for (final f in d.files) {
      try {
        if (await FileSystemEntity.type(f.path) == FileSystemEntityType.file) {
          await engine.queueFile(f.path);
        }
      } on Object catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$e')));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final cc = ChatColors.of(context);
    final account = ref.watch(accountProvider);
    final items =
        ref.watch(threadProvider(widget.threadId)).value ?? const <ChatItem>[];
    final enabled = account != null;

    if (widget.threadId == 'all' && items.isNotEmpty) {
      final newest = items.first.activityAt;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(readMarkProvider.notifier).markRead(newest);
      });
    }

    Widget body = Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [cc.wallpaperTop, cc.wallpaperBottom],
              ),
            ),
          ),
        ),
        if (items.isEmpty)
          Center(
            child: Container(
              margin: const EdgeInsets.all(24),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: cc.bubbleIn,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.forum_outlined,
                    size: 48,
                    color: theme.colorScheme.outline,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    account == null ? l.chatEmpty : l.chatEmptyPaired,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: cc.onBubbleIn,
                    ),
                  ),
                  if (account == null) ...[
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      key: const Key('go-setup'),
                      onPressed: () => context.go(Routes.devices),
                      icon: const Icon(Icons.qr_code_2),
                      label: Text(l.setupAction),
                    ),
                  ],
                ],
              ),
            ),
          )
        else
          _MessageList(items: items),
        if (_dragging)
          Positioned.fill(
            child: Container(
              margin: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: cc.accent, width: 2),
              ),
              alignment: Alignment.center,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.upload_file, size: 56, color: cc.accent),
                  const SizedBox(height: 8),
                  Text(l.dropFiles, style: theme.textTheme.titleMedium),
                ],
              ),
            ),
          ),
      ],
    );
    if (_isDesktop && enabled) {
      body = DropTarget(
        onDragEntered: (_) => setState(() => _dragging = true),
        onDragExited: (_) => setState(() => _dragging = false),
        onDragDone: (d) {
          setState(() => _dragging = false);
          _dropped(d);
        },
        child: body,
      );
    }
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _ThreadHeader(threadId: widget.threadId, onBack: widget.onBack),
            const RelayBanner(),
            Expanded(child: body),
            Composer(enabled: enabled),
          ],
        ),
      ),
    );
  }
}

class _ThreadHeader extends ConsumerWidget {
  const _ThreadHeader({required this.threadId, this.onBack});
  final String threadId;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final account = ref.watch(accountProvider);
    final n = ref.watch(peerCountProvider).value ?? 0;
    final online = ref.watch(statusProvider).value?.conn == RelayConn.online;
    final title = threadId == 'all' ? l.threadAll : threadId;
    final sub = account == null
        ? ''
        : '${l.devicesCount(n)} · ${online ? l.statusOnline : l.statusOffline}';
    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          bottom: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          if (onBack != null) BackButton(onPressed: onBack),
          const SizedBox(width: 6),
          ColorAvatar(seed: threadId, icon: Icons.devices, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (sub.isNotEmpty)
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: online
                          ? ChatColors.of(context).accent
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageList extends ConsumerStatefulWidget {
  const _MessageList({required this.items});
  final List<ChatItem> items; // newest first

  @override
  ConsumerState<_MessageList> createState() => _MessageListState();
}

class _MessageListState extends ConsumerState<_MessageList> {
  final _scroll = ScrollController();
  bool _showDown = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final show = _scroll.hasClients && _scroll.offset > 280;
      if (show != _showDown) setState(() => _showDown = show);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  String _dayLabel(BuildContext context, AppLocalizations l, DateTime d) {
    final now = DateTime.now();
    if (_sameDay(d, now)) return l.dayToday;
    if (_sameDay(d, now.subtract(const Duration(days: 1)))) {
      return l.dayYesterday;
    }
    final loc = Localizations.localeOf(context).toLanguageTag();
    return DateFormat(
      d.year == now.year ? 'd MMMM' : 'd MMMM y',
      loc,
    ).format(d);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final items = widget.items;
    final names = ref.watch(peerNamesProvider).value ?? const {};
    final cc = ChatColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    DateTime day(int i) =>
        DateTime.fromMillisecondsSinceEpoch(items[i].activityAt);
    bool same(int a, int b) =>
        b >= 0 &&
        b < items.length &&
        items[a].senderId == items[b].senderId &&
        items[a].direction == items[b].direction &&
        _sameDay(day(a), day(b)) &&
        (items[a].activityAt - items[b].activityAt).abs() < 5 * 60 * 1000;
    return LayoutBuilder(
      builder: (context, c) {
        final maxW = (c.maxWidth * 0.82).clamp(220.0, 520.0);
        final side = c.maxWidth > 900 ? (c.maxWidth - 860) / 2 : 0.0;
        return Stack(
          children: [
            ListView.builder(
              key: const Key('feed'),
              controller: _scroll,
              reverse: true,
              padding: EdgeInsets.fromLTRB(6 + side, 8, 6 + side, 8),
              itemCount: items.length,
              itemBuilder: (context, i) {
                final withPrev = same(i, i + 1); // older neighbour
                final withNext = same(i, i - 1); // newer neighbour
                final firstOfDay =
                    i == items.length - 1 || !_sameDay(day(i), day(i + 1));
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (firstOfDay)
                      Center(
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: dark
                                ? const Color(0xFF263646)
                                : const Color(0xFF6D8CA0),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            _dayLabel(context, l, day(i)),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    MessageBubble(
                      key: ValueKey(items[i].id),
                      item: items[i],
                      senderName: names[items[i].senderId],
                      showName: !withPrev,
                      tail: !withNext,
                      topGap: withPrev ? 1.5 : 6,
                      maxWidth: maxW,
                    ),
                  ],
                );
              },
            ),
            Positioned(
              right: 16 + side,
              bottom: 12,
              child: AnimatedScale(
                scale: _showDown ? 1 : 0,
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOut,
                child: Tooltip(
                  message: l.toBottom,
                  child: Material(
                    key: const Key('scroll-down'),
                    color: Theme.of(context).colorScheme.surface,
                    elevation: 3,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => _scroll.animateTo(
                        0,
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeOutCubic,
                      ),
                      child: SizedBox(
                        width: 42,
                        height: 42,
                        child: Icon(
                          Icons.keyboard_arrow_down,
                          color: cc.accent,
                          size: 28,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

const _imageExt = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'};

bool _isImage(ChatItem i) {
  if (i.kind == 'image') return true;
  final n = (i.fileName ?? '').toLowerCase();
  final dot = n.lastIndexOf('.');
  return dot >= 0 && _imageExt.contains(n.substring(dot + 1));
}

class MessageBubble extends ConsumerWidget {
  const MessageBubble({
    super.key,
    required this.item,
    this.senderName,
    this.showName = true,
    this.tail = true,
    this.topGap = 4,
    this.maxWidth = 480,
  });
  final ChatItem item;
  final String? senderName;
  final bool showName;
  final bool tail;
  final double topGap;
  final double maxWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final cc = ChatColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final out = item.direction == 'out';
    final bg = out ? cc.bubbleOut : cc.bubbleIn;
    final fg = out ? cc.onBubbleOut : cc.onBubbleIn;
    final timeColor = out ? cc.timeOut : cc.timeIn;
    final engine = ref.read(engineProvider);

    final meta = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _clock(context, item.createdAt),
          style: TextStyle(color: timeColor, fontSize: 11.5),
        ),
        if (_statusIcon(item, theme.colorScheme, l, engine, timeColor)
            case final w?) ...[
          const SizedBox(width: 3),
          w,
        ],
      ],
    );

    final path = item.localPath;
    final showImage =
        item.state != ItemState.deleted &&
        _isImage(item) &&
        path != null &&
        (item.state == ItemState.received || out) &&
        File(path).existsSync();

    Widget content;
    var pad = const EdgeInsets.fromLTRB(11, 6, 10, 5);
    if (item.state == ItemState.deleted) {
      content = Text(
        l.itemDeleted,
        style: TextStyle(color: fg, fontStyle: FontStyle.italic),
      );
    } else if (showImage) {
      pad = const EdgeInsets.all(3);
      content = ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: Stack(
          children: [
            GestureDetector(
              onTap: () => _openFile(context, path),
              child: Image.file(
                File(path),
                key: Key('img-${item.id}'),
                width: maxWidth * 0.8,
                height: maxWidth * 0.6,
                fit: BoxFit.cover,
                cacheWidth: 900,
                errorBuilder: (_, _, _) => SizedBox(
                  width: maxWidth * 0.8,
                  height: 80,
                  child: Center(child: Text(item.fileName ?? l.fileGeneric)),
                ),
              ),
            ),
            Positioned(
              right: 6,
              bottom: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF3A4651),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: DefaultTextStyle.merge(
                  style: const TextStyle(color: Colors.white),
                  child: meta,
                ),
              ),
            ),
          ],
        ),
      );
    } else if (item.kind == 'text') {
      content = Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.end,
        spacing: 10,
        children: [
          SelectableText(
            item.body ?? '',
            style: TextStyle(color: fg, fontSize: 15.5, height: 1.28),
          ),
          Padding(padding: const EdgeInsets.only(top: 2), child: meta),
        ],
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _FileBody(item: item, fg: fg, out: out, accent: cc.accent),
          Align(alignment: Alignment.centerRight, child: meta),
        ],
      );
    }

    final nameWidget = (!out && showName && !showImage)
        ? Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              senderName ?? shortId(item.senderId),
              style: TextStyle(
                color: senderColor(item.senderId, dark: dark),
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
              ),
            ),
          )
        : null;

    return Align(
      alignment: out ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth + BubbleBorder.tailWidth,
        ),
        child: GestureDetector(
          onLongPress:
              item.kind == 'text' &&
                  item.state != ItemState.deleted &&
                  (item.body ?? '').isNotEmpty
              ? () {
                  Clipboard.setData(ClipboardData(text: item.body ?? ''));
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text(l.copied)));
                }
              : null,
          child: Container(
            margin: EdgeInsets.only(
              top: topGap,
              left: out ? 0 : BubbleBorder.tailWidth + 6,
              right: out ? BubbleBorder.tailWidth + 6 : 0,
            ),
            padding: pad,
            decoration: ShapeDecoration(
              color: bg,
              shape: BubbleBorder(out: out, tail: tail),
              shadows: dark
                  ? null
                  : const [
                      BoxShadow(
                        color: Color(0x1A000000),
                        blurRadius: 1.5,
                        offset: Offset(0, 1),
                      ),
                    ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [?nameWidget, content],
            ),
          ),
        ),
      ),
    );
  }

  Widget? _statusIcon(
    ChatItem i,
    ColorScheme cs,
    AppLocalizations l,
    SyncEngine engine,
    Color color,
  ) {
    if (i.direction != 'out') return null;
    return switch (i.state) {
      ItemState.queued => Tooltip(
        message: i.error == null
            ? l.stateQueued
            : '${l.stateQueued}: ${i.error}',
        child: Icon(
          Icons.schedule,
          size: 14,
          color: color,
          key: const Key('st-queued'),
        ),
      ),
      ItemState.uploading => Icon(Icons.upload, size: 14, color: color),
      ItemState.sent => Tooltip(
        message: l.stateSent,
        child: Icon(
          Icons.done,
          size: 15,
          color: color,
          key: const Key('st-sent'),
        ),
      ),
      ItemState.failed => InkWell(
        onTap: () => engine.retry(i.id),
        child: Tooltip(
          message: '${l.stateFailed}: ${i.error ?? ''}',
          child: Icon(Icons.error_outline, size: 16, color: cs.error),
        ),
      ),
      _ => null,
    };
  }
}

Future<void> _openFile(BuildContext context, String path) async {
  final r = await OpenFilex.open(path);
  if (r.type != ResultType.done && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('${r.message} ($path)')));
  }
}

class _FileBody extends ConsumerWidget {
  const _FileBody({
    required this.item,
    required this.fg,
    required this.out,
    required this.accent,
  });
  final ChatItem item;
  final Color fg;
  final bool out;
  final Color accent;

  IconData get _icon => switch (item.kind) {
    'image' => Icons.image_outlined,
    'video' => Icons.movie_outlined,
    'audio' => Icons.audiotrack,
    _ => Icons.insert_drive_file_outlined,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final engine = ref.read(engineProvider);
    final s = item.state;
    final busy = s == ItemState.uploading || s == ItemState.downloading;
    final canOpen =
        item.localPath != null &&
        (s == ItemState.received || item.direction == 'out');
    final circle = out ? Colors.white : accent;
    final onCircle = out ? accent : Colors.white;
    Widget action;
    if (s == ItemState.remote) {
      action = IconButton.filled(
        key: Key('dl-${item.id}'),
        tooltip: l.download,
        style: IconButton.styleFrom(
          backgroundColor: circle,
          foregroundColor: onCircle,
          fixedSize: const Size(46, 46),
        ),
        icon: const Icon(Icons.arrow_downward),
        onPressed: () => engine.download(item.id).catchError((Object e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text('$e')));
          }
        }),
      );
    } else if (busy) {
      action = SizedBox(
        width: 46,
        height: 46,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CircleAvatar(radius: 23, backgroundColor: circle),
            SizedBox(
              width: 46,
              height: 46,
              child: CircularProgressIndicator(
                value: item.progress > 0 ? item.progress : null,
                strokeWidth: 3,
                color: onCircle,
                backgroundColor: circle,
              ),
            ),
            IconButton(
              key: Key('cancel-${item.id}'),
              tooltip: l.cancel,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 46, height: 46),
              onPressed: () => engine.cancelTransfer(item.id),
              icon: Icon(Icons.close, size: 18, color: onCircle),
            ),
          ],
        ),
      );
    } else {
      action = InkWell(
        customBorder: const CircleBorder(),
        onTap: canOpen ? () => _openFile(context, item.localPath!) : null,
        child: CircleAvatar(
          radius: 23,
          backgroundColor: circle,
          child: Icon(_icon, color: onCircle),
        ),
      );
    }
    final sub = StringBuffer(fmtBytes(item.size));
    if (busy) sub.write(' · ${(item.progress * 100).toStringAsFixed(0)}%');
    if (s == ItemState.remote) sub.write(' · ${l.tapToDownload}');
    if (item.error != null && s == ItemState.remote) {
      sub.write(' · ${item.error}');
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        action,
        const SizedBox(width: 10),
        Flexible(
          child: InkWell(
            onTap: canOpen ? () => _openFile(context, item.localPath!) : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.fileName ?? l.fileGeneric,
                  style: TextStyle(color: fg, fontWeight: FontWeight.w600),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  sub.toString(),
                  style: TextStyle(
                    color: fg.withValues(alpha: 0.75),
                    fontSize: 12.5,
                  ),
                ),
                if (busy)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: item.progress > 0 ? item.progress : null,
                        minHeight: 3,
                        color: out ? Colors.white : accent,
                        backgroundColor: out
                            ? const Color(0xFF6AAEF0)
                            : const Color(0xFFD5E3F0),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (canOpen && item.direction == 'in')
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: fg, size: 18),
            onSelected: (v) => v == 'save'
                ? _saveAs(context, item)
                : _openFile(context, item.localPath!),
            itemBuilder: (_) => [
              PopupMenuItem(value: 'open', child: Text(l.open)),
              PopupMenuItem(value: 'save', child: Text(l.saveAs)),
            ],
          ),
      ],
    );
  }

  Future<void> _saveAs(BuildContext context, ChatItem i) async {
    final l = AppLocalizations.of(context);
    final f = File(i.localPath!);
    if (!await f.exists()) return;
    try {
      final String? saved;
      if (Platform.isAndroid) {
        saved = await _filesChannel.invokeMethod<String>('saveAs', {
          'path': f.absolute.path,
          'name': i.fileName ?? 'file',
        });
      } else {
        // file_picker 13.4.1 writes the whole buffer itself. Ask for a path
        // with an empty buffer, then copy the source without loading it.
        final uri = await FilePicker.saveFile(
          fileName: i.fileName ?? 'file',
          bytes: Uint8List(0),
        );
        if (uri == null) return;
        final dest = _pickerDest(uri);
        if (dest == null) {
          throw StateError('save location is not a local file');
        }
        if (dest.absolute.path != f.absolute.path) {
          await f.copy(dest.absolute.path);
        }
        saved = dest.absolute.path;
      }
      if (saved != null && context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l.savedAt(saved))));
      }
    } on Object catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }
}

const _filesChannel = MethodChannel('selfbox/files');

/// A path the desktop save dialog returned, or null when it is not a file.
File? _pickerDest(Uri uri) {
  if (uri.scheme != 'file' && uri.scheme.isNotEmpty) return null;
  final path = uri.scheme.isEmpty ? uri.path : uri.toFilePath();
  if (path.startsWith('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path)) {
    return File(path);
  }
  return null;
}

// ----------------------------------------------------------------- composer

class Composer extends ConsumerStatefulWidget {
  const Composer({super.key, required this.enabled});
  final bool enabled;

  @override
  ConsumerState<Composer> createState() => _ComposerState();
}

class _ComposerState extends ConsumerState<Composer> {
  final _ctl = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final t = _ctl.text.trim();
    if (t.isEmpty || !widget.enabled) return;
    _ctl.clear();
    await ref.read(engineProvider).queueText(t);
    _focus.requestFocus();
  }

  Future<void> _attach() async {
    final l = AppLocalizations.of(context);
    final engine = ref.read(engineProvider);
    final files = await FilePicker.pickFiles();
    for (final f in files) {
      try {
        var path = f.path;
        if (path == null) {
          // content:// (Android SAF): copy into app storage first.
          final dir = Directory(
            '${engine.dataDir.path}/outgoing/${DateTime.now().microsecondsSinceEpoch}',
          );
          await dir.create(recursive: true);
          final dst = File('${dir.path}/${f.name}');
          final sink = dst.openWrite();
          await sink.addStream(f.readAsByteStream());
          await sink.close();
          path = dst.path;
        }
        await engine.queueFile(path);
      } on Object catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('${l.attach}: $e')));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final cc = ChatColors.of(context);
    final field = TextField(
      key: const Key('composer'),
      controller: _ctl,
      focusNode: _focus,
      enabled: widget.enabled,
      minLines: 1,
      maxLines: 6,
      textInputAction: _isDesktop
          ? TextInputAction.send
          : TextInputAction.newline,
      keyboardType: TextInputType.multiline,
      style: const TextStyle(fontSize: 15.5),
      decoration: InputDecoration(
        hintText: widget.enabled ? l.composerHint : l.composerDisabledHint,
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 11),
      ),
    );
    return SafeArea(
      top: false,
      child: Container(
        color: cs.surface,
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    IconButton(
                      key: const Key('attach'),
                      onPressed: widget.enabled ? _attach : null,
                      tooltip: l.attach,
                      icon: Transform.rotate(
                        angle: 0.785,
                        child: const Icon(Icons.attach_file),
                      ),
                    ),
                    Expanded(
                      child: _isDesktop
                          ? CallbackShortcuts(
                              bindings: {
                                const SingleActivator(LogicalKeyboardKey.enter):
                                    _send,
                                const SingleActivator(
                                  LogicalKeyboardKey.numpadEnter,
                                ): _send,
                              },
                              child: field,
                            )
                          : field,
                    ),
                    const SizedBox(width: 12),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            ListenableBuilder(
              listenable: _ctl,
              builder: (context, _) {
                final has = widget.enabled && _ctl.text.trim().isNotEmpty;
                return AnimatedScale(
                  scale: has ? 1 : 0.88,
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOut,
                  child: IconButton.filled(
                    key: const Key('send'),
                    onPressed: has ? _send : null,
                    tooltip: l.send,
                    style: IconButton.styleFrom(
                      backgroundColor: has
                          ? cc.accent
                          : cs.surfaceContainerHigh,
                      foregroundColor: has ? Colors.white : cs.onSurfaceVariant,
                      disabledBackgroundColor: cs.surfaceContainerHigh,
                      disabledForegroundColor: cs.outline,
                      fixedSize: const Size(48, 48),
                    ),
                    icon: const Icon(Icons.send_rounded),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
