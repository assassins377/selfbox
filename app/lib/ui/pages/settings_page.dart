import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_identity.dart';
import '../../l10n/app_localizations.dart';
import '../../protocol/constants.dart';
import '../settings_controller.dart';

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
