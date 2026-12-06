import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:selfbox/ui/settings_controller.dart';

import 'package:selfbox/ui/providers.dart';

import 'support/test_engine.dart';

void main() {
  test('theme and locale survive a restart', () async {
    final e = testEngine();
    final c1 = ProviderContainer(
      overrides: [engineProvider.overrideWithValue(e)],
    );
    addTearDown(c1.dispose);
    c1.read(settingsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    c1.read(settingsProvider.notifier).setThemeMode(ThemeMode.dark);
    c1.read(settingsProvider.notifier).setLocale(const Locale('ru'));
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final c2 = ProviderContainer(
      overrides: [engineProvider.overrideWithValue(e)],
    );
    addTearDown(c2.dispose);
    c2.read(settingsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(c2.read(settingsProvider).themeMode, ThemeMode.dark);
    expect(c2.read(settingsProvider).locale, const Locale('ru'));
  });
}
