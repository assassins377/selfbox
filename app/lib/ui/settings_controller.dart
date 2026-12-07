import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'providers.dart';

/// UI settings, persisted in the drift `kv` table (theme and language).
@immutable
class AppSettings {
  const AppSettings({this.themeMode = ThemeMode.system, this.locale});

  final ThemeMode themeMode;

  /// null = follow the system language.
  final Locale? locale;

  AppSettings copyWith({ThemeMode? themeMode, Locale? Function()? locale}) =>
      AppSettings(
        themeMode: themeMode ?? this.themeMode,
        locale: locale != null ? locale() : this.locale,
      );
}

class SettingsController extends Notifier<AppSettings> {
  static const _kTheme = 'ui.theme';
  static const _kLocale = 'ui.locale';

  @override
  AppSettings build() {
    final e = ref.read(engineProvider);
    return AppSettings(
      themeMode: _themeMode(e.uiTheme),
      locale: e.uiLocale.isEmpty ? null : Locale(e.uiLocale),
    );
  }

  Future<void> _save(String key, String value) async {
    try {
      await ref.read(engineProvider).db.setKv(key, value);
    } on Object {
      // ignore: settings are best-effort
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    ref.read(engineProvider).uiTheme = mode.name;
    await _save(_kTheme, mode.name);
  }

  Future<void> setLocale(Locale? locale) async {
    state = state.copyWith(locale: () => locale);
    final code = locale?.languageCode ?? '';
    ref.read(engineProvider).uiLocale = code;
    await _save(_kLocale, code);
  }
}

ThemeMode _themeMode(String name) => ThemeMode.values.firstWhere(
  (m) => m.name == name,
  orElse: () => ThemeMode.system,
);

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(
  SettingsController.new,
);
