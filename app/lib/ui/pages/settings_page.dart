import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_identity.dart';
import '../../l10n/app_localizations.dart';
import '../../protocol/constants.dart';
import '../../platform/desktop_channel.dart';
import '../providers.dart';
import '../settings_controller.dart';
import 'diag_page.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final settings = ref.watch(settingsProvider);
    final ctrl = ref.read(settingsProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: Text(l.navSettings)),
      body: ListView(
        key: const Key('settings-list'),
        children: [
          ListTile(
            leading: const Icon(Icons.brightness_6_outlined),
            title: Text(l.settingsTheme),
            trailing: DropdownButton<ThemeMode>(
              key: const Key('theme-dropdown'),
              value: settings.themeMode,
              onChanged: (m) => ctrl.setThemeMode(m ?? ThemeMode.system),
              items: [
                DropdownMenuItem(
                  value: ThemeMode.system,
                  child: Text(l.themeSystem),
                ),
                DropdownMenuItem(
                  value: ThemeMode.light,
                  child: Text(l.themeLight),
                ),
                DropdownMenuItem(
                  value: ThemeMode.dark,
                  child: Text(l.themeDark),
                ),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.language),
            title: Text(l.settingsLanguage),
            trailing: DropdownButton<String>(
              value: settings.locale?.languageCode ?? '',
              onChanged: (code) => ctrl.setLocale(
                code == null || code.isEmpty ? null : Locale(code),
              ),
              items: [
                DropdownMenuItem(value: '', child: Text(l.languageSystem)),
                const DropdownMenuItem(value: 'ru', child: Text('Русский')),
                const DropdownMenuItem(value: 'en', child: Text('English')),
              ],
            ),
          ),
          if (ref.watch(accountProvider) != null) const _LanSettings(),
          const _RuntimeSettings(),
          ListTile(
            key: const Key('open-diag'),
            leading: const Icon(Icons.troubleshoot_outlined),
            title: Text(l.diagTitle),
            subtitle: Text(l.diagHelp),
            onTap: () {
              Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: (_) => const DiagPage()));
            },
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(l.about),
            subtitle: Text(l.aboutBody(kAppName, kAppVersion, kProtoVersion)),
          ),
        ],
      ),
    );
  }
}

class _LanSettings extends ConsumerStatefulWidget {
  const _LanSettings();

  @override
  ConsumerState<_LanSettings> createState() => _LanSettingsState();
}

class _LanSettingsState extends ConsumerState<_LanSettings> {
  late final TextEditingController _manual;

  @override
  void initState() {
    super.initState();
    _manual = TextEditingController(text: ref.read(engineProvider).lanManual);
  }

  @override
  void dispose() {
    _manual.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final engine = ref.watch(engineProvider);
    return Column(
      children: [
        const Divider(),
        ListTile(
          leading: const Icon(Icons.wifi),
          title: Text(l.lanRoute),
          subtitle: Text(l.lanRouteHelp),
          isThreeLine: true,
          trailing: DropdownButton<String>(
            key: const Key('lan-mode'),
            value: engine.lanMode,
            onChanged: (m) async {
              if (m == null) return;
              await engine.setLanMode(m);
              if (mounted) setState(() {});
            },
            items: [
              DropdownMenuItem(value: 'auto', child: Text(l.lanAuto)),
              DropdownMenuItem(value: 'lan', child: Text(l.lanOnly)),
              DropdownMenuItem(value: 'relay', child: Text(l.lanRelay)),
            ],
          ),
        ),
        ListTile(
          title: Text(l.lanAddress),
          subtitle: TextField(
            key: const Key('lan-manual'),
            controller: _manual,
            decoration: InputDecoration(helperText: l.lanAddressHelp),
            onSubmitted: (v) async {
              await engine.setLanManual(v);
              if (mounted) _manual.text = engine.lanManual;
            },
          ),
        ),
      ],
    );
  }
}

class _RuntimeSettings extends ConsumerStatefulWidget {
  const _RuntimeSettings();

  @override
  ConsumerState<_RuntimeSettings> createState() => _RuntimeSettingsState();
}

class _RuntimeSettingsState extends ConsumerState<_RuntimeSettings> {
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final engine = ref.watch(engineProvider);
    return Column(
      children: [
        if (Platform.isAndroid)
          SwitchListTile(
            key: const Key('bg-keep'),
            secondary: const Icon(Icons.stay_current_portrait),
            title: Text(l.bgKeep),
            subtitle: Text(l.bgKeepHelp),
            value: engine.keepAwake,
            onChanged: (v) async {
              await engine.setKeepAwake(v);
              if (mounted) setState(() {});
            },
          ),
        if (desktopShell) ...[
          SwitchListTile(
            key: const Key('desk-autostart'),
            secondary: const Icon(Icons.login),
            title: Text(l.deskAutostart),
            subtitle: Text(l.deskAutostartHelp),
            value: engine.launchAtLogin,
            onChanged: (v) async {
              await engine.setLaunchAtLogin(v);
              if (mounted) setState(() {});
            },
          ),
          SwitchListTile(
            key: const Key('desk-hide'),
            secondary: const Icon(Icons.desktop_windows_outlined),
            title: Text(l.deskHide),
            subtitle: Text(l.deskHideHelp),
            value: engine.hideToTray,
            onChanged: (v) async {
              final messenger = ScaffoldMessenger.of(context);
              await engine.setHideToTray(v);
              if (!mounted) return;
              setState(() {});
              if (v && !engine.hideToTray) {
                messenger.showSnackBar(SnackBar(content: Text(l.trayMissing)));
              }
            },
          ),
        ],
      ],
    );
  }
}
