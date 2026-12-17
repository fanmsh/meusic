import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/meusic_theme.dart';
import '../../providers/core_providers.dart';

class GlassPanel extends ConsumerWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.radius = 26,
    this.border = true,
  });
  final Widget child;
  final double radius;
  final bool border;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(settingsProvider.select((s) => s.glassEnabled));
    final theme = Theme.of(context);
    final surface = theme.extension<MeusicSurfaces>();
    final rounded = BorderRadius.circular(radius);
    final panel = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: rounded,
        color: enabled
            ? surface?.glass ?? theme.colorScheme.surface.withValues(alpha: .88)
            : surface?.elevated ?? theme.colorScheme.surface,
        border: border
            ? Border.all(color: surface?.glassBorder ?? theme.dividerColor)
            : null,
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
    return ClipRRect(
      borderRadius: rounded,
      child: enabled
          ? BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: surface?.blurSigma ?? 22,
                sigmaY: surface?.blurSigma ?? 22,
              ),
              child: panel,
            )
          : panel,
    );
  }
}

Future<T?> showMeusicSheet<T>(BuildContext context, WidgetBuilder builder) =>
    showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      sheetAnimationStyle:
          MediaQuery.disableAnimationsOf(context) ||
              ProviderScope.containerOf(
                context,
                listen: false,
              ).read(settingsProvider).reducedMotion
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: Duration(milliseconds: 300),
              reverseDuration: Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
            ),
      builder: (context) => GlassPanel(
        radius: 30,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 34,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.onSurfaceVariant
                        .withValues(alpha: .5),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Flexible(child: builder(context)),
              ],
            ),
          ),
        ),
      ),
    );

void showMeusicMessage(
  BuildContext context,
  String message, {
  SnackBarAction? action,
}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), action: action));
}
