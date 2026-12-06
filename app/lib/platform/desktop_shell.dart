/// Applies the saved Linux tray and autostart choices once the window exists.
///
/// This widget sits above [MaterialApp], so it cannot read [AppLocalizations].
/// The menu labels follow the saved language, then the system language.
library;

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app_identity.dart';
import '../ui/providers.dart';
import 'desktop_autostart.dart';
import 'desktop_channel.dart';

class DesktopHost extends ConsumerStatefulWidget {
  const DesktopHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<DesktopHost> createState() => _DesktopHostState();
}

class _DesktopHostState extends ConsumerState<DesktopHost> {
  @override
  void initState() {
    super.initState();
    if (!Platform.isLinux) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _apply());
  }

  Future<void> _apply() async {
    if (!mounted) return;
    final engine = ref.read(engineProvider);
    final saved = await engine.db.getKv('ui.locale');
    final ru = saved == null || saved.isEmpty
        ? Platform.localeName.toLowerCase().startsWith('ru')
        : saved == 'ru';
    await setTrayMenu(
      open: ru ? 'Открыть' : 'Open',
      quit: ru ? 'Выход' : 'Quit',
    );
    final hidden = await setHideOnClose(engine.hideToTray);
    if (engine.hideToTray && !hidden && mounted) {
      await engine.setHideToTray(false);
    }
    await applyAutostart(
      enabled: engine.launchAtLogin,
      appId: kAppId,
      name: kAppName,
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
