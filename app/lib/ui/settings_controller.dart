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
  bool _touched = false;

  @override
  AppSettings build() {
    _load();
    return const AppSettings();
  }

  Future<void> _load() async {
    try {
      final db = ref.read(engineProvider).db;
      final t = await db.getKv(_kTheme);
      final l = await db.getKv(_kLocale);
      if (_touched) return;
      state = AppSettings(
        themeMode: ThemeMode.values.firstWhere(
          (m) => m.name == t,
          orElse: () => ThemeMode.system,
        ),
        locale: l == null || l.isEmpty ? null : Locale(l),
      );
    } on Object {
      // no database (tests tearing down): keep defaults
    }
  }

  void _save(String key, String? value) {
    try {
      ref.read(engineProvider).db.setKv(key, value).ignore();
    } on Object {
      // ignore: settings are best-effort
    }
  }

  void setThemeMode(ThemeMode mode) {
    _touched = true;
    state = state.copyWith(themeMode: mode);
    _save(_kTheme, mode.name);
  }

  void setLocale(Locale? locale) {
    _touched = true;
    state = state.copyWith(locale: () => locale);
    _save(_kLocale, locale?.languageCode ?? '');
  }
}

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(
  SettingsController.new,
);
