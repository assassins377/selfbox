import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:selfbox/ui/settings_controller.dart';

import 'package:selfbox/ui/providers.dart';

import 'support/test_engine.dart';

void main() {
  test('theme and locale survive a restart', () async {
    final e = testEngine();
    addTearDown(() async {
      await e.db.close();
      e.dataDir.deleteSync(recursive: true);
    });
    await e.db.setKv('ui.theme', 'light');
    await e.db.setKv('ui.locale', 'en');
    await e.load();
    final c1 = ProviderContainer(
      overrides: [engineProvider.overrideWithValue(e)],
    );
    addTearDown(c1.dispose);
    expect(c1.read(settingsProvider).themeMode, ThemeMode.light);
    await c1.read(settingsProvider.notifier).setThemeMode(ThemeMode.dark);
    await c1.read(settingsProvider.notifier).setLocale(const Locale('ru'));
    expect(c1.read(settingsProvider).themeMode, ThemeMode.dark);
    expect(c1.read(settingsProvider).locale, const Locale('ru'));

    e.uiTheme = 'system';
    e.uiLocale = '';
    await e.load();
    final c2 = ProviderContainer(
      overrides: [engineProvider.overrideWithValue(e)],
    );
    addTearDown(c2.dispose);
    expect(c2.read(settingsProvider).themeMode, ThemeMode.dark);
    expect(c2.read(settingsProvider).locale, const Locale('ru'));
  });

  test('a theme change is kept even if kv still has the old value', () async {
    final e = testEngine();
    addTearDown(() async {
      await e.db.close();
      e.dataDir.deleteSync(recursive: true);
    });
    await e.db.setKv('ui.theme', 'light');
    await e.load();
    final c = ProviderContainer(
      overrides: [engineProvider.overrideWithValue(e)],
    );
    addTearDown(c.dispose);
    expect(c.read(settingsProvider).themeMode, ThemeMode.light);
    final pending = c
        .read(settingsProvider.notifier)
        .setThemeMode(ThemeMode.dark);
    expect(c.read(settingsProvider).themeMode, ThemeMode.dark);
    expect(e.uiTheme, 'dark');
    await pending;
    expect(await e.db.getKv('ui.theme'), 'dark');
  });

  test('lan.manual is loaded into the engine', () async {
    final e = testEngine();
    addTearDown(() async {
      await e.db.close();
      e.dataDir.deleteSync(recursive: true);
    });
    await e.db.setKv('lan.manual', '10.0.0.2');
    await e.load();
    expect(e.lanManual, '10.0.0.2');
    await e.setLanManual(' 192.168.1.20 , 10.0.0.2 ');
    expect(e.lanManual, '192.168.1.20,10.0.0.2');
    expect(await e.db.getKv('lan.manual'), '192.168.1.20,10.0.0.2');
  });
}
