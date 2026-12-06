import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import 'app_theme.dart';
import 'pages/chat_page.dart';
import 'providers.dart';

/// Breakpoint between phone (bottom bar) and desktop (two panes) layouts.
const double kWideLayout = 720;

/// Width of the chat-list pane on desktop.
const double kSidebarWidth = 320;

class HomeShell extends ConsumerWidget {
  const HomeShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  void _go(int index) =>
      shell.goBranch(index, initialLocation: index == shell.currentIndex);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final wide = MediaQuery.sizeOf(context).width >= kWideLayout;
    if (wide) {
      final cc = ChatColors.of(context);
      return Scaffold(
        backgroundColor: cc.sidebar,
        body: Row(
          children: [
            SizedBox(
              width: kSidebarWidth,
              child: ColoredBox(
                color: cc.sidebar,
                child: ChatListPane(
                  onOpen: (id) {
                    ref.read(selectedThreadProvider.notifier).select(id);
                    if (shell.currentIndex != 0) _go(0);
                  },
                  menu: _SideMenu(current: shell.currentIndex, onGo: _go),
                ),
              ),
            ),
            VerticalDivider(
              width: 1,
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
            Expanded(child: shell),
          ],
        ),
      );
    }
    final destinations = [
      (Icons.chat_bubble_outline, Icons.chat_bubble, l.navChat),
      (Icons.devices_other_outlined, Icons.devices_other, l.navDevices),
      (Icons.settings_outlined, Icons.settings, l.navSettings),
    ];
    return Scaffold(
      body: shell,
      bottomNavigationBar: NavigationBar(
        height: 64,
        selectedIndex: shell.currentIndex,
        onDestinationSelected: _go,
        destinations: [
          for (final (icon, selected, label) in destinations)
            NavigationDestination(
              icon: Icon(icon),
              selectedIcon: Icon(selected),
              label: label,
            ),
        ],
      ),
    );
  }
}

/// Hamburger menu of the desktop sidebar (chats / devices / settings).
class _SideMenu extends StatelessWidget {
  const _SideMenu({required this.current, required this.onGo});
  final int current;
  final ValueChanged<int> onGo;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    PopupMenuItem<int> item(int i, IconData icon, String label, Key key) =>
        PopupMenuItem(
          key: key,
          value: i,
          child: Row(
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: 12),
              Text(label),
            ],
          ),
        );
    return PopupMenuButton<int>(
      key: const Key('side-menu'),
      tooltip: l.menu,
      icon: const Icon(Icons.menu),
      onSelected: onGo,
      itemBuilder: (_) => [
        item(0, Icons.chat_bubble_outline, l.navChat, const Key('menu-chat')),
        item(
          1,
          Icons.devices_other_outlined,
          l.navDevices,
          const Key('menu-devices'),
        ),
        item(
          2,
          Icons.settings_outlined,
          l.navSettings,
          const Key('menu-settings'),
        ),
      ],
    );
  }
}
