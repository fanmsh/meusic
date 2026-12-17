import 'dart:ui' show FontFeature, lerpDouble;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

const kMeusicBottomClearance = 148.0;

@immutable
class MeusicSurfaces extends ThemeExtension<MeusicSurfaces> {
  const MeusicSurfaces({
    required this.canvas,
    required this.panel,
    required this.elevated,
    required this.glass,
    required this.glassBorder,
    required this.blurSigma,
  });

  final Color canvas, panel, elevated, glass, glassBorder;
  final double blurSigma;

  @override
  MeusicSurfaces copyWith({
    Color? canvas,
    Color? panel,
    Color? elevated,
    Color? glass,
    Color? glassBorder,
    double? blurSigma,
  }) => MeusicSurfaces(
    canvas: canvas ?? this.canvas,
    panel: panel ?? this.panel,
    elevated: elevated ?? this.elevated,
    glass: glass ?? this.glass,
    glassBorder: glassBorder ?? this.glassBorder,
    blurSigma: blurSigma ?? this.blurSigma,
  );

  @override
  MeusicSurfaces lerp(covariant MeusicSurfaces? other, double t) {
    if (other == null) return this;
    return MeusicSurfaces(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      panel: Color.lerp(panel, other.panel, t)!,
      elevated: Color.lerp(elevated, other.elevated, t)!,
      glass: Color.lerp(glass, other.glass, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      blurSigma: lerpDouble(blurSigma, other.blurSigma, t)!,
    );
  }
}

abstract final class MeusicTheme {
  static const roseCrimson = Color(0xFFFA243C);
  static const rose = Color(0xFFFF375F);
  static Color activeHighlight(BuildContext context) =>
      Theme.of(context).colorScheme.primary;
  static Color glassDivider(BuildContext context) =>
      Theme.of(context).extension<MeusicSurfaces>()!.glassBorder;
  static const transitionDuration = Duration(milliseconds: 260);
  static const transitionCurve = Curves.easeInOutCubic;
  static const tabularFigures = TextStyle(
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static final dark = _build(
    Brightness.dark,
    const MeusicSurfaces(
      canvas: Color(0xFF000000),
      panel: Color(0xFF0C0C10),
      elevated: Color(0xFF1C1C22),
      glass: Color(0xDD1C1C22),
      glassBorder: Color(0x26FFFFFF),
      blurSigma: 22,
    ),
  );

  static final oled = _build(
    Brightness.dark,
    const MeusicSurfaces(
      canvas: Color(0xFF000000),
      panel: Color(0xFF000000),
      elevated: Color(0xFF000000),
      glass: Color(0xE6000000),
      glassBorder: Color(0x33FFFFFF),
      blurSigma: 22,
    ),
  );

  static final light = _build(
    Brightness.light,
    const MeusicSurfaces(
      canvas: Color(0xFFFFFFFF),
      panel: Color(0xFFF2F2F7),
      elevated: Color(0xFFFFFFFF),
      glass: Color(0xE6FFFFFF),
      glassBorder: Color(0x1F000000),
      blurSigma: 22,
    ),
  );

  static ThemeData _build(Brightness brightness, MeusicSurfaces surfaces) {
    final dark = brightness == Brightness.dark;
    final colors =
        ColorScheme.fromSeed(
          seedColor: roseCrimson,
          brightness: brightness,
        ).copyWith(
          primary: dark ? rose : roseCrimson,
          onPrimary: Colors.white,
          surface: surfaces.canvas,
          surfaceContainer: surfaces.panel,
          surfaceContainerHighest: surfaces.elevated,
          onSurface: dark ? Colors.white : const Color(0xFF121217),
          onSurfaceVariant: dark
              ? const Color(0xFFB7B7C2)
              : const Color(0xFF525260),
        );
    final base = ThemeData(
      colorScheme: colors,
      scaffoldBackgroundColor: surfaces.canvas,
    );
    return base.copyWith(
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          ...base.pageTransitionsTheme.builders,
          TargetPlatform.android: const CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: const CupertinoPageTransitionsBuilder(),
        },
      ),
      extensions: [surfaces],
      textTheme: base.textTheme.copyWith(
        displaySmall: base.textTheme.displaySmall?.copyWith(
          fontSize: 34,
          fontWeight: FontWeight.w800,
          letterSpacing: -.75,
        ),
        titleLarge: base.textTheme.titleLarge?.copyWith(
          fontSize: 22,
          fontWeight: FontWeight.w700,
        ),
        bodyLarge: base.textTheme.bodyLarge?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w500,
        ),
        bodySmall: base.textTheme.bodySmall?.copyWith(
          fontSize: 13,
          color: colors.onSurfaceVariant,
        ),
      ),
    );
  }
}
