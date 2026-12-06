import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'app_identity.dart';
import 'app_routes.dart';
import 'l10n/app_localizations.dart';
import 'ui/home_shell.dart';
import 'ui/pages/chat_page.dart';
import 'ui/pages/devices_page.dart';
import 'ui/pages/settings_page.dart';
import 'ui/app_theme.dart';
import 'ui/settings_controller.dart';

export 'app_routes.dart';

GoRouter buildRouter() => GoRouter(
  initialLocation: Routes.chat,
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => HomeShell(shell: shell),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(path: Routes.chat, builder: (_, _) => const ChatPage()),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: Routes.devices,
              builder: (_, _) => const DevicesPage(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: Routes.settings,
              builder: (_, _) => const SettingsPage(),
            ),
          ],
        ),
      ],
    ),
  ],
);

/// Router is a provider so tests can create a fresh one per ProviderScope.
final routerProvider = Provider<GoRouter>((ref) {
  final router = buildRouter();
  ref.onDispose(router.dispose);
  return router;
});

class SelfboxApp extends ConsumerWidget {
  const SelfboxApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    return MaterialApp.router(
      title: kAppName,
      debugShowCheckedModeBanner: false,
      routerConfig: ref.watch(routerProvider),
      themeMode: settings.themeMode,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      locale: settings.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
    );
  }
}
