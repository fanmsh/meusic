import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/meusic_theme.dart';
import '../../providers/core_providers.dart';
import '../components/glass_panel.dart';

const meusicNavHeight = 64.0;

class FloatingNavBar extends ConsumerWidget {
  const FloatingNavBar({
    super.key,
    required this.index,
    required this.onSelected,
  });
  final int index;
  final ValueChanged<int> onSelected;

  static const _tabs = [
    ('Home', Icons.home_outlined, Icons.home_rounded),
    ('Explore', Icons.explore_outlined, Icons.explore_rounded),
    ('Radio', Icons.sensors_rounded, Icons.sensors_rounded),
    ('Library', Icons.library_music_outlined, Icons.library_music_rounded),
    ('Search', Icons.search_rounded, Icons.search_rounded),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final reduced =
        ref.watch(settingsProvider.select((s) => s.reducedMotion)) ||
        MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 240);
    final highlight = MeusicTheme.activeHighlight(context);
    return GlassPanel(
      radius: 32,
      child: SizedBox(
        height: meusicNavHeight,
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            fit: StackFit.expand,
            children: [
              IgnorePointer(
                child: AnimatedAlign(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  alignment: AlignmentDirectional(
                    2 * index / (_tabs.length - 1) - 1,
                    0,
                  ),
                  child: FractionallySizedBox(
                    widthFactor: 1 / _tabs.length,
                    child: Container(
                      height: meusicNavHeight - 12,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: highlight.withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(26),
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final (i, tab) in _tabs.indexed)
                    Expanded(
                      child: Semantics(
                        selected: i == index,
                        button: true,
                        label: tab.$1,
                        excludeSemantics: true,
                        child: InkWell(
                          onTap: () => onSelected(i),
                          borderRadius: BorderRadius.circular(24),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              AnimatedScale(
                                duration: duration,
                                curve: Curves.easeOutCubic,
                                scale: i == index ? 1.08 : 1,
                                child: Icon(
                                  i == index ? tab.$3 : tab.$2,
                                  size: 22,
                                  color: i == index
                                      ? highlight
                                      : theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 4),
                              AnimatedDefaultTextStyle(
                                duration: duration,
                                curve: Curves.easeOutCubic,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: i == index
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: i == index
                                      ? highlight
                                      : theme.colorScheme.onSurfaceVariant,
                                ),
                                child: Text(tab.$1),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
