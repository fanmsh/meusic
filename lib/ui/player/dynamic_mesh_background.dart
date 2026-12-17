import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/artwork_palette.dart';
import '../../data/models/settings_models.dart';

class DynamicMeshBackground extends StatefulWidget {
  const DynamicMeshBackground({
    super.key,
    required this.palette,
    required this.style,
    required this.reducedMotion,
  });

  final ArtworkPalette palette;
  final PlayerBackgroundStyle style;
  final bool reducedMotion;

  @override
  State<DynamicMeshBackground> createState() => _DynamicMeshBackgroundState();
}

class _DynamicMeshBackgroundState extends State<DynamicMeshBackground> {
  static const _motionInterval = Duration(milliseconds: 75);
  static const _ticksPerCycle = 320; // One drift cycle every 24 seconds.
  final _phase = ValueNotifier<double>(0);
  Timer? _motion;
  int _motionTick = 0;

  void _setMotion(bool enabled) {
    if (enabled) {
      final startTick = _motionTick;
      _motion ??= Timer.periodic(_motionInterval, (timer) {
        _motionTick = (startTick + timer.tick) % _ticksPerCycle;
        _phase.value = _motionTick / _ticksPerCycle;
      });
    } else {
      _motion?.cancel();
      _motion = null;
    }
  }

  @override
  void dispose() {
    _motion?.cancel();
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced =
        widget.reducedMotion || MediaQuery.disableAnimationsOf(context);
    final still = reduced || widget.style != PlayerBackgroundStyle.dynamicMesh;
    _setMotion(!still && TickerMode.valuesOf(context).enabled);
    return TweenAnimationBuilder<ArtworkPalette>(
      tween: _PaletteTween(end: widget.palette),
      duration: reduced ? Duration.zero : const Duration(milliseconds: 500),
      builder: (context, palette, _) => switch (widget.style) {
        PlayerBackgroundStyle.minimalDark => const ColoredBox(
          color: Color(0xFF111115),
          child: SizedBox.expand(),
        ),
        PlayerBackgroundStyle.ambientWash => Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: palette.surfaceWash,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    palette.meshColors[0],
                    palette.meshColors[1],
                    palette.surfaceWash,
                  ],
                ),
              ),
            ),
            _vignette,
          ],
        ),
        PlayerBackgroundStyle.dynamicMesh => LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.biggest;
            return ClipRect(
              child: Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.none,
                children: [
                  ColoredBox(color: palette.surfaceWash),
                  for (final (index, color) in palette.meshColors.indexed)
                    _orb(size, index, color, still),
                  _vignette,
                ],
              ),
            );
          },
        ),
      },
    );
  }

  Widget _orb(Size size, int index, Color color, bool still) {
    final radius = size.longestSide * (index.isEven ? .56 : .45);
    final orb = RepaintBoundary(
      child: CustomPaint(painter: _OrbPainter(color), isComplex: true),
    );
    Offset drift(double phase) {
      final t = phase * math.pi * 2;
      return Offset(
        size.width * .18 * math.sin(t + index * 1.9),
        size.height * .12 * math.cos(t + index * 1.6),
      );
    }

    return Positioned(
      left: size.width * (index.isEven ? .17 : .83) - radius,
      top: size.height * (index < 2 ? .22 : .77) - radius,
      width: radius * 2,
      height: radius * 2,
      child: still
          ? Transform.translate(offset: drift(0), child: orb)
          : ValueListenableBuilder<double>(
              valueListenable: _phase,
              child: orb,
              builder: (_, phase, child) =>
                  Transform.translate(offset: drift(phase), child: child),
            ),
    );
  }
}

const _vignette = RepaintBoundary(
  child: DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x22000000), Color(0x10000000), Color(0x79000000)],
      ),
    ),
  ),
);

class _PaletteTween extends Tween<ArtworkPalette> {
  _PaletteTween({required ArtworkPalette end}) : super(end: end);

  @override
  ArtworkPalette lerp(double t) {
    final from = begin!;
    final to = end!;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return ArtworkPalette(
      primary: mix(from.primary, to.primary),
      secondary: mix(from.secondary, to.secondary),
      accent: mix(from.accent, to.accent),
      surfaceWash: mix(from.surfaceWash, to.surfaceWash),
      meshColors: List.generate(
        to.meshColors.length,
        (i) => mix(from.meshColors[i], to.meshColors[i]),
      ),
    );
  }
}

class _OrbPainter extends CustomPainter {
  _OrbPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: [color, color.withValues(alpha: 0)],
          stops: const [.05, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _OrbPainter oldDelegate) =>
      oldDelegate.color != color;
}
