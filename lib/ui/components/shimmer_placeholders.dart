import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/core_providers.dart';

class ShimmerPlaceholders extends ConsumerStatefulWidget {
  const ShimmerPlaceholders.shelf({super.key, this.count = 3}) : shelf = true;
  const ShimmerPlaceholders.tracks({super.key, this.count = 5}) : shelf = false;
  final bool shelf;
  final int count;

  @override
  ConsumerState<ShimmerPlaceholders> createState() => _ShimmerState();
}

class _ShimmerState extends ConsumerState<ShimmerPlaceholders>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(settingsProvider.select((s) => s.reducedMotion));
    if (!reduced && !_animation.isAnimating) _animation.repeat();
    if (reduced && _animation.isAnimating) _animation.stop();
    final base = Theme.of(context).colorScheme.onSurface;
    Widget box(double? width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
      ),
    );
    final items = widget.shelf
        ? Row(
            children: List.generate(
              widget.count,
              (_) => Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AspectRatio(aspectRatio: 1, child: box(null, 0)),
                      const SizedBox(height: 9),
                      box(70, 11),
                    ],
                  ),
                ),
              ),
            ),
          )
        : Column(
            children: List.generate(
              widget.count,
              (_) => Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: Row(
                  children: [
                    box(48, 48),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        box(120, 12),
                        const SizedBox(height: 8),
                        box(85, 9),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _animation,
        child: items,
        builder: (context, child) => ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) {
            final x = reduced ? -2.0 : -2 + _animation.value * 4;
            return LinearGradient(
              begin: Alignment(x - 1, 0),
              end: Alignment(x + 1, .2),
              colors: [
                base.withValues(alpha: .08),
                base.withValues(alpha: .16),
                base.withValues(alpha: .08),
              ],
            ).createShader(bounds);
          },
          child: child,
        ),
      ),
    );
  }
}
