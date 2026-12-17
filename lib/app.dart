import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/meusic_theme.dart';
import 'data/models/settings_models.dart';
import 'providers/auth_providers.dart';
import 'providers/backup_providers.dart';
import 'providers/core_providers.dart';
import 'ui/shell/app_router.dart';

class MeusicApp extends ConsumerWidget {
  const MeusicApp({super.key, this.themeMode});
  final AppThemeMode? themeMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(googleAuthProvider, (_, _) {});
    ref.watch(startupBackupProvider);
    final (preference, reduced) = ref.watch(
      settingsProvider.select((s) => (s.themeMode, s.reducedMotion)),
    );
    final mode = themeMode ?? preference;
    return MaterialApp.router(
      title: 'Meusic',
      debugShowCheckedModeBanner: false,
      routerConfig: ref.watch(appRouterProvider),
      theme: MeusicTheme.light,
      darkTheme: mode == AppThemeMode.oled
          ? MeusicTheme.oled
          : MeusicTheme.dark,
      themeMode: switch (mode) {
        AppThemeMode.system => ThemeMode.system,
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.dark || AppThemeMode.oled => ThemeMode.dark,
      },
      themeAnimationDuration:
          reduced || MediaQuery.maybeDisableAnimationsOf(context) == true
          ? Duration.zero
          : MeusicTheme.transitionDuration,
      themeAnimationCurve: MeusicTheme.transitionCurve,
    );
  }
}
