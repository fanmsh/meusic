import 'dart:math' as math;

import 'package:flutter/services.dart';

const MethodChannel _audioEffectsChannel = MethodChannel(
  'com.meusic.app/audio_effects',
);

/// Standard 5-band center frequencies (Hz) used as preset anchor points and
/// fallback UI bands before Android ExoPlayer allocates an audio session.
const List<double> defaultEqualizerBandFrequencies = <double>[
  60,
  230,
  910,
  3600,
  14000,
];

/// Immutable snapshot of a single hardware equalizer band.
class EqualizerBandInfo {
  const EqualizerBandInfo({
    required this.index,
    required this.lowerFrequency,
    required this.upperFrequency,
    required this.centerFrequency,
    required this.gainDb,
  });

  final int index;
  final double lowerFrequency;
  final double upperFrequency;
  final double centerFrequency;
  final double gainDb;
}

/// Snapshot of device hardware equalizer capabilities and current band gains.
class EqualizerParametersInfo {
  const EqualizerParametersInfo({
    required this.minDecibels,
    required this.maxDecibels,
    required this.bands,
    required this.isHardwareAttached,
  });

  /// Creates a standard 5-band fallback descriptor when playback hasn't
  /// opened an audio session yet.
  factory EqualizerParametersInfo.fallback({
    List<double> gainsDb = const <double>[],
    bool attached = false,
  }) {
    const ranges = <(double, double)>[
      (30, 120),
      (120, 460),
      (460, 1800),
      (1800, 7000),
      (7000, 20000),
    ];
    return EqualizerParametersInfo(
      minDecibels: -15,
      maxDecibels: 15,
      isHardwareAttached: attached,
      bands: <EqualizerBandInfo>[
        for (var i = 0; i < defaultEqualizerBandFrequencies.length; i++)
          EqualizerBandInfo(
            index: i,
            lowerFrequency: ranges[i].$1,
            upperFrequency: ranges[i].$2,
            centerFrequency: defaultEqualizerBandFrequencies[i],
            gainDb: (i < gainsDb.length ? gainsDb[i] : 0.0)
                .clamp(-15.0, 15.0)
                .toDouble(),
          ),
      ],
    );
  }

  final double minDecibels;
  final double maxDecibels;
  final List<EqualizerBandInfo> bands;
  final bool isHardwareAttached;
}

/// Built-in equalizer presets defined at standard 5-band anchor frequencies.
enum EqualizerPreset {
  flat('flat', 'Flat', <double>[0, 0, 0, 0, 0]),
  bassBoost('bass_boost', 'Bass Boost', <double>[6, 4.5, 0, -1, 0]),
  pop('pop', 'Pop', <double>[-1.5, 2, 4, 2.5, -1]),
  rock('rock', 'Rock', <double>[4.5, 2, -1.5, 2.5, 4]),
  jazz('jazz', 'Jazz', <double>[3, 1.5, -1.5, 2.5, 3.5]),
  classical('classical', 'Classical', <double>[4, 2.5, -1, 2, 3.5]),
  vocal('vocal', 'Vocal', <double>[-2, 1, 4.5, 3.5, 0.5]),
  electronic('electronic', 'Electronic', <double>[5, 3, -0.5, 2.5, 5]),
  acoustic('acoustic', 'Acoustic', <double>[2.5, 1.5, 1, 2.5, 2]),
  hipHop('hip_hop', 'Hip-Hop', <double>[5.5, 3.5, -1, 1.5, 3]),
  custom('custom', 'Custom', <double>[0, 0, 0, 0, 0]);

  const EqualizerPreset(this.id, this.label, this.anchorGainsDb);

  final String id;
  final String label;
  final List<double> anchorGainsDb;

  /// Resolves a stored preset identifier, falling back to [EqualizerPreset.flat].
  static EqualizerPreset fromId(String? id) {
    for (final preset in EqualizerPreset.values) {
      if (preset.id == id) return preset;
    }
    return EqualizerPreset.flat;
  }
}

/// Interpolates [preset] gains onto arbitrary hardware [centerFrequencies] in
/// log-frequency space, clamped to [[minDb], [maxDb]].
List<double> interpolateEqualizerPreset(
  EqualizerPreset preset,
  List<double> centerFrequencies, {
  double minDb = -15,
  double maxDb = 15,
}) {
  final anchors = defaultEqualizerBandFrequencies;
  final gains = preset.anchorGainsDb;
  final loBound = math.min(minDb, maxDb);
  final hiBound = math.max(minDb, maxDb);

  return <double>[
    for (final hz in centerFrequencies)
      _interpolateAtFrequency(
        hz,
        anchors,
        gains,
      ).clamp(loBound, hiBound).toDouble(),
  ];
}

double _interpolateAtFrequency(
  double hz,
  List<double> anchors,
  List<double> gains,
) {
  if (!hz.isFinite || hz <= 0 || hz <= anchors.first) {
    return gains.first;
  }
  if (hz >= anchors.last) {
    return gains.last;
  }
  final logHz = math.log(hz);
  for (var i = 0; i < anchors.length - 1; i++) {
    final lo = anchors[i];
    final hi = anchors[i + 1];
    if (hz >= lo && hz <= hi) {
      final logLo = math.log(lo);
      final logHi = math.log(hi);
      final t = (logHz - logLo) / (logHi - logLo);
      return gains[i] + (gains[i + 1] - gains[i]) * t;
    }
  }
  return gains.last;
}

/// Formats a band center frequency concisely for EQ labels (e.g. `60 Hz`, `3.6 kHz`).
String formatBandFrequency(double hz) {
  if (!hz.isFinite || hz <= 0) return '0 Hz';
  if (hz >= 1000) {
    final khz = hz / 1000;
    if ((khz - khz.roundToDouble()).abs() < 0.05) {
      return '${khz.round()} kHz';
    }
    return '${khz.toStringAsFixed(1)} kHz';
  }
  return '${hz.round()} Hz';
}

/// Launches Android's system audio effect control panel for the active session.
Future<bool> openSystemEqualizer({int? audioSessionId}) async {
  try {
    final result = await _audioEffectsChannel.invokeMethod<bool>(
      'openSystemEqualizer',
      <String, Object?>{
        if (audioSessionId != null && audioSessionId > 0)
          'audioSessionId': audioSessionId,
      },
    );
    return result ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}
