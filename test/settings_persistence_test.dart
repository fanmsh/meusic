import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meusic/core/utils/audio_effects.dart';
import 'package:meusic/data/models/playlist_models.dart';
import 'package:meusic/data/models/settings_models.dart';
import 'package:meusic/providers/core_providers.dart';
import 'package:meusic/providers/room_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('settings serialize and tolerate missing or invalid fields', () {
    final settings = MeusicSettings(
      themeMode: AppThemeMode.oled,
      loudnessNormalization: true,
      playbackSpeed: 1.5,
      roomRelayUrl: 'wss://example.org/room',
      homeSections: [
        const HomeSectionPref(sectionId: 'repeat', position: 2, visible: false),
      ],
    );
    expect(
      MeusicSettings.fromJson(
        jsonDecode(jsonEncode(settings.toJson())) as Map<String, Object?>,
      ).toJson(),
      settings.toJson(),
    );
    final defaults = MeusicSettings.fromJson({
      'playbackSpeed': 'fast',
      'roomRelayUrl': 'bad',
      'themeMode': 'unknown',
    });
    expect(defaults.playbackSpeed, 1);
    expect(defaults.roomRelayUrl, '');
    expect(defaults.roomRelayUrl, MeusicSettings.defaultRoomRelayUrl);
    expect(defaults.themeMode, AppThemeMode.system);
    expect(defaults.hapticsEnabled, isTrue);
    expect(defaults.showLyricPreview, isTrue);
    expect(defaults.keepScreenOn, isFalse);
    expect(defaults.hidePlayerHandle, isFalse);
    expect(defaults.hideCategoryChips, isFalse);
    expect(defaults.speedDialEnabled, isFalse);
    final updated = defaults.copyWith(
      hapticsEnabled: false,
      showLyricPreview: false,
      keepScreenOn: true,
      hidePlayerHandle: true,
      hideCategoryChips: true,
      speedDialEnabled: true,
    );
    expect(
      MeusicSettings.fromJson(updated.toJson()).toJson(),
      updated.toJson(),
    );
    expect(updated.hapticsEnabled, isFalse);
    expect(updated.showLyricPreview, isFalse);
    expect(updated.keepScreenOn, isTrue);
    expect(updated.hidePlayerHandle, isTrue);
    expect(updated.hideCategoryChips, isTrue);
    expect(updated.speedDialEnabled, isTrue);
  });

  test(
    'hydrates without blocking and retains edits made before hydration',
    () async {
      SharedPreferences.setMockInitialValues({
        SettingsController.storageKey: jsonEncode(
          MeusicSettings(
            themeMode: AppThemeMode.oled,
            roomRelayUrl: 'wss://example.org/ws',
          ).toJson(),
        ),
      });
      final prefs = await SharedPreferences.getInstance();
      final pending = Completer<SharedPreferences>();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWith((ref) => pending.future),
        ],
      );
      addTearDown(container.dispose);
      expect(container.read(settingsProvider).themeMode, AppThemeMode.system);
      expect(MeusicSettings.defaultRoomRelayUrl, '');
      expect(container.read(roomRelayUrlProvider), isNull);
      final controller = container.read(settingsProvider.notifier);
      controller.update((s) => s.copyWith(playbackSpeed: 1.75));
      pending.complete(prefs);
      await controller.hydrated;
      await Future<void>.delayed(Duration.zero);
      expect(container.read(settingsProvider).themeMode, AppThemeMode.oled);
      expect(container.read(settingsProvider).playbackSpeed, 1.75);
      expect(
        container.read(roomRelayUrlProvider),
        Uri.parse('wss://example.org/ws'),
      );
      final saved = jsonDecode(
        prefs.getString(SettingsController.storageKey)!,
      ) as Map<String, Object?>;
      expect(saved['themeMode'], 'oled');
      expect(saved['playbackSpeed'], 1.75);
    },
  );

  test(
    'Phase 1 playback settings serialize, clamp invalid inputs, and interpolate EQ presets',
    () {
      final full = MeusicSettings(
        skipSilence: true,
        playbackPitch: 1.35,
        crossfadeSeconds: 8,
        equalizerEnabled: true,
        equalizerPreset: 'bass_boost',
        equalizerBandGainsDb: const [6.0, 4.5, 0.0, -1.0, 0.0],
      );
      final roundTripped = MeusicSettings.fromJson(
        jsonDecode(jsonEncode(full.toJson())) as Map<String, Object?>,
      );
      expect(roundTripped.skipSilence, isTrue);
      expect(roundTripped.playbackPitch, 1.35);
      expect(roundTripped.crossfadeSeconds, 8);
      expect(roundTripped.equalizerEnabled, isTrue);
      expect(roundTripped.equalizerPreset, 'bass_boost');
      expect(roundTripped.equalizerBandGainsDb, [6.0, 4.5, 0.0, -1.0, 0.0]);

      final clamped = MeusicSettings.fromJson({
        'playbackPitch': 5.0,
        'crossfadeSeconds': 42,
        'equalizerPreset': 'non_existent_preset',
        'equalizerBandGainsDb': [50, -40, 'bad', double.nan],
      });
      expect(clamped.playbackPitch, 2.0);
      expect(clamped.crossfadeSeconds, 12);
      expect(clamped.equalizerPreset, 'flat');
      expect(clamped.equalizerBandGainsDb, [24.0, -24.0]);

      expect(
        interpolateEqualizerPreset(
          EqualizerPreset.bassBoost,
          defaultEqualizerBandFrequencies,
        ),
        [6.0, 4.5, 0.0, -1.0, 0.0],
      );
      final customBands = interpolateEqualizerPreset(
        EqualizerPreset.bassBoost,
        const [30, 120, 4000, 16000],
      );
      expect(customBands.first, 6.0);
      expect(customBands[1], closeTo(5.2, 0.25));
      expect(customBands.last, 0.0);
      expect(formatBandFrequency(60), '60 Hz');
      expect(formatBandFrequency(3600), '3.6 kHz');
      expect(formatBandFrequency(14000), '14 kHz');
    },
  );
}
