import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/utils/audio_effects.dart';
import '../../../providers/core_providers.dart';
import '../../../providers/player_providers.dart';
import '../screen_components.dart';

/// Multi-band hardware equalizer with built-in presets, custom band faders,
/// and direct launch of Android's system audio effect control panel.
class EqualizerScreen extends ConsumerWidget {
  const EqualizerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final infoAsync = ref.watch(equalizerInfoProvider);
    final info =
        infoAsync.value ??
        EqualizerParametersInfo.fallback(
          gainsDb: settings.equalizerBandGainsDb,
        );
    final activePreset = EqualizerPreset.fromId(settings.equalizerPreset);
    final bandFreqs = <double>[
      for (final band in info.bands) band.centerFrequency,
    ];
    final displayedGains = _resolveDisplayedGains(
      info: info,
      savedGains: settings.equalizerBandGainsDb,
      preset: activePreset,
    );

    void updateSettings(
      void Function(bool enabled, EqualizerPreset preset, List<double> gains)
      apply,
    ) {
      apply(settings.equalizerEnabled, activePreset, displayedGains);
    }

    Future<void> launchSystemEq() async {
      final sessionId = ref
          .read(audioHandlerProvider)
          .value
          ?.androidAudioSessionId;
      final opened = await openSystemEqualizer(audioSessionId: sessionId);
      if (!opened && context.mounted) {
        notice(context, 'No system equalizer app available on this device.');
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Equalizer')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Enable Equalizer'),
            subtitle: Text(
              info.isHardwareAttached
                  ? '${info.bands.length}-band hardware pipeline active'
                  : 'Preset ready · attaches automatically when playback starts',
            ),
            value: settings.equalizerEnabled,
            onChanged: (enabled) => updateSettings((_, preset, gains) {
              ref
                  .read(settingsProvider.notifier)
                  .update(
                    (s) => s.copyWith(
                      equalizerEnabled: enabled,
                      equalizerPreset: preset.id,
                      equalizerBandGainsDb: gains,
                    ),
                  );
            }),
          ),
          const SizedBox(height: 12),
          Text('Presets', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in EqualizerPreset.values)
                ChoiceChip(
                  label: Text(preset.label),
                  selected: activePreset == preset,
                  onSelected: (_) {
                    final gains = preset == EqualizerPreset.custom
                        ? displayedGains
                        : interpolateEqualizerPreset(
                            preset,
                            bandFreqs,
                            minDb: info.minDecibels,
                            maxDb: info.maxDecibels,
                          );
                    ref
                        .read(settingsProvider.notifier)
                        .update(
                          (s) => s.copyWith(
                            equalizerEnabled: true,
                            equalizerPreset: preset.id,
                            equalizerBandGainsDb: gains,
                          ),
                        );
                  },
                ),
            ],
          ),
          const SizedBox(height: 20),
          Text('Frequency Bands', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          _BandFaderRow(
            info: info,
            gains: displayedGains,
            enabled: settings.equalizerEnabled,
            onBandChanged: (index, db) {
              final nextGains = List<double>.of(displayedGains);
              nextGains[index] = db;
              ref
                  .read(settingsProvider.notifier)
                  .update(
                    (s) => s.copyWith(
                      equalizerEnabled: true,
                      equalizerPreset: EqualizerPreset.custom.id,
                      equalizerBandGainsDb: nextGains,
                    ),
                  );
            },
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () {
                  ref
                      .read(settingsProvider.notifier)
                      .update(
                        (s) => s.copyWith(
                          equalizerPreset: EqualizerPreset.flat.id,
                          equalizerBandGainsDb: List<double>.filled(
                            info.bands.length,
                            0.0,
                          ),
                        ),
                      );
                },
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Reset to Flat'),
              ),
              FilledButton.tonalIcon(
                onPressed: launchSystemEq,
                icon: const Icon(Icons.tune_rounded),
                label: const Text('Open System Equalizer'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static List<double> _resolveDisplayedGains({
    required EqualizerParametersInfo info,
    required List<double> savedGains,
    required EqualizerPreset preset,
  }) {
    if (savedGains.length == info.bands.length) {
      return <double>[
        for (final g in savedGains)
          g.clamp(info.minDecibels, info.maxDecibels).toDouble(),
      ];
    }
    if (savedGains.isEmpty && preset != EqualizerPreset.custom) {
      return interpolateEqualizerPreset(
        preset,
        <double>[for (final b in info.bands) b.centerFrequency],
        minDb: info.minDecibels,
        maxDb: info.maxDecibels,
      );
    }
    return <double>[
      for (var i = 0; i < info.bands.length; i++)
        (i < savedGains.length ? savedGains[i] : info.bands[i].gainDb)
            .clamp(info.minDecibels, info.maxDecibels)
            .toDouble(),
    ];
  }
}

class _BandFaderRow extends StatelessWidget {
  const _BandFaderRow({
    required this.info,
    required this.gains,
    required this.enabled,
    required this.onBandChanged,
  });

  final EqualizerParametersInfo info;
  final List<double> gains;
  final bool enabled;
  final void Function(int index, double gainDb) onBandChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final availableWidth = (MediaQuery.sizeOf(context).width - 32).clamp(
      280.0,
      720.0,
    );
    final bandCount = info.bands.isEmpty ? 1 : info.bands.length;
    final columnWidth = bandCount <= 5
        ? (availableWidth / bandCount).clamp(54.0, 100.0)
        : 64.0;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < info.bands.length; i++)
                SizedBox(
                  width: columnWidth,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _formatDb(gains[i]),
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: enabled
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      SizedBox(
                        height: 170,
                        child: RotatedBox(
                          quarterTurns: 3,
                          child: Slider(
                            min: info.minDecibels,
                            max: info.maxDecibels,
                            value: gains[i]
                                .clamp(info.minDecibels, info.maxDecibels)
                                .toDouble(),
                            onChanged: (value) => onBandChanged(i, value),
                          ),
                        ),
                      ),
                      Text(
                        formatBandFrequency(info.bands[i].centerFrequency),
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static String _formatDb(double db) {
    final rounded = (db * 10).round() / 10;
    final sign = rounded > 0 ? '+' : '';
    return '$sign${rounded.toStringAsFixed(1)}';
  }
}
