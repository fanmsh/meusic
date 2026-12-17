import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

class ArtworkPalette {
  ArtworkPalette({
    required this.primary,
    required this.secondary,
    required this.accent,
    required this.surfaceWash,
    required Iterable<Color> meshColors,
  }) : meshColors = List.unmodifiable(meshColors) {
    if (this.meshColors.length != 4) {
      throw ArgumentError.value(
        this.meshColors.length,
        'meshColors.length',
        'Expected four colors',
      );
    }
  }

  final Color primary, secondary, accent, surfaceWash;
  final List<Color> meshColors;

  static final fallback = ArtworkPalette(
    primary: const Color(0xFF501323),
    secondary: const Color(0xFF29172F),
    accent: const Color(0xFF763044),
    surfaceWash: const Color(0xFF180E16),
    meshColors: const [
      Color(0xFF501323),
      Color(0xFF29172F),
      Color(0xFF763044),
      Color(0xFF180E16),
    ],
  );
}

abstract final class ArtworkPaletteExtractor {
  static const capacity = 64;
  static const _sampleSize = 32;
  static final _cache = <Object, ArtworkPalette>{};
  static final _pending = <Object, Future<ArtworkPalette>>{};

  static Future<ArtworkPalette> fromImageProvider(
    ImageProvider<Object> provider, {
    ImageConfiguration configuration = ImageConfiguration.empty,
  }) async {
    try {
      final key = await provider.obtainKey(configuration);
      final hit = _cache.remove(key);
      if (hit != null) {
        _cache[key] = hit;
        return hit;
      }
      return await _pending.putIfAbsent(key, () async {
        try {
          final palette = await _extract(provider, configuration);
          _cache[key] = palette;
          if (_cache.length > capacity) _cache.remove(_cache.keys.first);
          return palette;
        } finally {
          _pending.remove(key);
        }
      });
    } catch (_) {
      // ImageProvider may report a FlutterError instead of an Exception.
      return ArtworkPalette.fallback;
    }
  }

  static Future<ArtworkPalette> _extract(
    ImageProvider<Object> provider,
    ImageConfiguration configuration,
  ) async {
    final stream = provider.resolve(configuration);
    final ready = Completer<ImageInfo>();
    final listener = ImageStreamListener(
      (image, _) {
        if (ready.isCompleted) {
          image.dispose();
        } else {
          ready.complete(image);
        }
      },
      onError: (error, stack) {
        if (!ready.isCompleted) ready.completeError(error, stack);
      },
    );
    final ImageInfo frame;
    try {
      stream.addListener(listener);
      frame = await ready.future;
    } finally {
      stream.removeListener(listener);
    }
    try {
      return await _sample(frame.image);
    } finally {
      frame.dispose();
    }
  }

  static Future<ArtworkPalette> _sample(ui.Image image) async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      const Rect.fromLTWH(0, 0, 32, 32),
      Paint()..filterQuality = FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    final ui.Image small;
    try {
      small = await picture.toImage(_sampleSize, _sampleSize);
    } finally {
      picture.dispose();
    }
    final data = await small
        .toByteData(format: ui.ImageByteFormat.rawStraightRgba)
        .whenComplete(small.dispose);
    if (data == null) return ArtworkPalette.fallback;
    final bins = List<double>.filled(24, 0);
    for (var i = 0; i < data.lengthInBytes; i += 4) {
      if (data.getUint8(i + 3) < 128) continue;
      final hsl = HSLColor.fromColor(
        Color.fromARGB(
          255,
          data.getUint8(i),
          data.getUint8(i + 1),
          data.getUint8(i + 2),
        ),
      );
      if (hsl.saturation < .09 || hsl.lightness < .06 || hsl.lightness > .95) {
        continue;
      }
      bins[(hsl.hue ~/ 15) % bins.length] += hsl.saturation;
    }
    final ranked = List.generate(bins.length, (i) => i)
      ..sort((a, b) => bins[b].compareTo(bins[a]));
    final main = ranked.first;
    if (bins[main] == 0) return ArtworkPalette.fallback;
    final alternate = ranked.where((i) {
      final gap = (i - main).abs();
      return bins[i] > 0 && gap >= 3 && gap <= 21;
    }).firstOrNull;
    final hue = main * 15 + 7.5;
    final secondHue = alternate == null
        ? (hue + 48) % 360
        : alternate * 15 + 7.5;
    final colors = [
      _safe(hue, .62, .19),
      _safe(secondHue, .48, .16),
      _safe((hue + 16) % 360, .64, .29),
      _safe(secondHue, .27, .09),
    ];
    return ArtworkPalette(
      primary: colors[0],
      secondary: colors[1],
      accent: colors[2],
      surfaceWash: colors[3],
      meshColors: colors,
    );
  }

  static Color _safe(double hue, double saturation, double lightness) {
    // 0.12 luminance yields >6:1 against white, leaving interpolation headroom.
    var hsl = HSLColor.fromAHSL(
      1,
      hue,
      saturation.clamp(.2, .68),
      lightness.clamp(.08, .30),
    );
    var color = hsl.toColor();
    while (color.computeLuminance() > .12) {
      hsl = hsl.withLightness(hsl.lightness * .9);
      color = hsl.toColor();
    }
    return color;
  }
}
