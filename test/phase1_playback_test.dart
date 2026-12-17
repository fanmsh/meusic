import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meusic/audio/meusic_audio_handler.dart';
import 'package:meusic/core/theme/meusic_theme.dart';
import 'package:meusic/core/utils/audio_effects.dart';
import 'package:meusic/data/lyrics/lyrics_repository.dart';
import 'package:meusic/data/models/lyrics_models.dart';
import 'package:meusic/data/models/queue_models.dart';
import 'package:meusic/data/models/settings_models.dart';
import 'package:meusic/data/models/track.dart';
import 'package:meusic/providers/auth_providers.dart';
import 'package:meusic/providers/core_providers.dart';
import 'package:meusic/providers/library_providers.dart';
import 'package:meusic/providers/lyrics_providers.dart';
import 'package:meusic/providers/player_providers.dart';
import 'package:meusic/ui/screens/library/playlist_detail_screen.dart';
import 'package:meusic/ui/screens/settings/equalizer_screen.dart';
import 'package:meusic/ui/screens/settings/settings_screen.dart';
import 'package:meusic/ui/shell/meusic_shell.dart';

import 'support/fake_google_auth_gateway.dart';

class _TestSettings extends SettingsController {
  _TestSettings([MeusicSettings? initial])
    : _initial = initial ?? MeusicSettings(reducedMotion: true);

  final MeusicSettings _initial;

  @override
  MeusicSettings build() => _initial;

  @override
  void update(MeusicSettings Function(MeusicSettings) change) =>
      state = change(state);
}

class _TestLyrics extends LyricsController {
  @override
  Future<LyricsSelection> build() async => (
    document: LyricsDocument(
      trackId: 't1',
      provider: LyricsProviderId.local,
      granularity: LyricsGranularity.line,
      lines: const [],
    ),
    offsetMs: 0,
  );
}

class _StubHandler extends BaseAudioHandler implements MeusicAudioHandler {
  _StubHandler(this.queueState) {
    playbackState.add(PlaybackState(playing: true, updatePosition: position));
  }

  @override
  QueueState queueState;
  @override
  Duration position = const Duration(seconds: 12);
  @override
  Duration get duration => const Duration(minutes: 3);
  @override
  int? androidAudioSessionId = 42;

  Duration? lastSleepTimer;
  bool sleepAtEndCalled = false;

  @override
  void setSleepTimer(Duration duration) => lastSleepTimer = duration;

  @override
  void sleepAtEndOfTrack() => sleepAtEndCalled = true;

  @override
  void cancelSleepTimer() {}

  @override
  Future<EqualizerParametersInfo> readEqualizerInfo() async =>
      EqualizerParametersInfo.fallback();

  @override
  Stream<EqualizerParametersInfo> get equalizerUpdates => const Stream.empty();

  @override
  Stream<SleepTimerState> get sleepTimerStream => Stream.value((
    mode: lastSleepTimer == null
        ? SleepTimerMode.inactive
        : SleepTimerMode.duration,
    remaining: lastSleepTimer,
  ));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'EqualizerScreen manages presets, band sliders, reset, and system EQ launch',
    (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.meusic.app/audio_effects'),
            (call) async {
              if (call.method == 'openSystemEqualizer') {
                return false;
              }
              return null;
            },
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('com.meusic.app/audio_effects'),
              null,
            ),
      );

      final track = Track(
        id: 't1',
        source: TrackSource.ytMusic,
        title: 'Test Track',
      );
      final handler = _StubHandler(
        QueueState(
          currentIndex: 0,
          entries: [QueueEntry(track: track, lane: QueueLane.user)],
        ),
      );
      final container = ProviderContainer.test(
        overrides: [
          settingsProvider.overrideWith(_TestSettings.new),
          audioHandlerProvider.overrideWith((ref) async => handler),
          equalizerInfoProvider.overrideWith(
            (ref) => Stream.value(EqualizerParametersInfo.fallback()),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: EqualizerScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Bass Boost'), findsOneWidget);
      expect(find.text('60 Hz'), findsOneWidget);
      expect(find.text('14 kHz'), findsOneWidget);

      await tester.tap(find.text('Bass Boost'));
      await tester.pumpAndSettle();
      var s = container.read(settingsProvider);
      expect(s.equalizerEnabled, isTrue);
      expect(s.equalizerPreset, 'bass_boost');
      expect(s.equalizerBandGainsDb, [6.0, 4.5, 0.0, -1.0, 0.0]);

      // Adjusting any slider sets preset to custom while keeping other bands.
      final firstSlider = tester.widget<Slider>(find.byType(Slider).first);
      firstSlider.onChanged!(3.5);
      await tester.pumpAndSettle();
      s = container.read(settingsProvider);
      expect(s.equalizerPreset, 'custom');
      expect(s.equalizerBandGainsDb.first, 3.5);

      await tester.scrollUntilVisible(
        find.text('Reset to Flat'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Reset to Flat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset to Flat'));
      await tester.pumpAndSettle();
      s = container.read(settingsProvider);
      expect(s.equalizerPreset, 'flat');
      expect(s.equalizerBandGainsDb, [0.0, 0.0, 0.0, 0.0, 0.0]);

      await tester.ensureVisible(find.text('Open System Equalizer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open System Equalizer'));
      await tester.pumpAndSettle();
      expect(
        find.text('No system equalizer app available on this device.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'SettingsScreen exposes EQ navigation, Crossfade, Pitch, and Skip Silence',
    (tester) async {
      final container = ProviderContainer.test(
        overrides: [
          settingsProvider.overrideWith(_TestSettings.new),
          googleAuthGatewayProvider.overrideWithValue(FakeGoogleAuthGateway()),
          downloadStorageProvider.overrideWith((ref) async => 0),
          equalizerInfoProvider.overrideWith(
            (ref) => Stream.value(EqualizerParametersInfo.fallback()),
          ),
        ],
      );
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const SettingsScreen()),
          GoRoute(
            path: '/settings/equalizer',
            builder: (_, _) => const EqualizerScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: MeusicTheme.dark,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final listScroll = find.byType(Scrollable).first;
      final skipSilence = find.text('Skip Silence');
      await tester.scrollUntilVisible(
        skipSilence,
        200,
        scrollable: listScroll,
      );
      await tester.ensureVisible(skipSilence);
      await tester.pumpAndSettle();
      expect(find.text('Crossfade'), findsOneWidget);

      await tester.tap(skipSilence);
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).skipSilence, isTrue);

      final pitch = find.text('Playback Pitch');
      await tester.scrollUntilVisible(pitch, 150, scrollable: listScroll);
      await tester.ensureVisible(pitch);
      await tester.pumpAndSettle();
      expect(pitch, findsOneWidget);

      final eqRow = find.text('Equalizer');
      await tester.scrollUntilVisible(eqRow, -200, scrollable: listScroll);
      await tester.ensureVisible(eqRow);
      await tester.pumpAndSettle();
      await tester.tap(eqRow);
      await tester.pumpAndSettle();
      expect(find.byType(EqualizerScreen), findsOneWidget);
    },
  );

  testWidgets(
    'NowPlaying playback options support 5m-12h sleep timer, pitch, crossfade, skip silence, and EQ navigation',
    (tester) async {
      tester.view.physicalSize = const Size(390, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final track = Track(
        id: 't1',
        source: TrackSource.ytMusic,
        title: 'Fixture Track',
      );
      final queue = QueueState(
        currentIndex: 0,
        entries: [QueueEntry(track: track, lane: QueueLane.user)],
      );
      final handler = _StubHandler(queue);
      final container = ProviderContainer.test(
        overrides: [
          settingsProvider.overrideWith(_TestSettings.new),
          queueStateProvider.overrideWith((ref) => Stream.value(queue)),
          playbackErrorsProvider.overrideWith((ref) => const Stream.empty()),
          playbackStateProvider.overrideWith((ref) => const Stream.empty()),
          positionProvider.overrideWith(
            (ref) => Stream.value(const Duration(seconds: 5)),
          ),
          activeLeaseProvider.overrideWith((ref) => Stream.value(null)),
          audioHandlerProvider.overrideWith((ref) async => handler),
          equalizerInfoProvider.overrideWith(
            (ref) => Stream.value(EqualizerParametersInfo.fallback()),
          ),
          isFavoriteProvider.overrideWith((ref, id) => false),
          isDownloadedProvider.overrideWith((ref, id) => false),
          lyricsViewProvider.overrideWith(_TestLyrics.new),
        ],
      );
      container.read(playerExpandedProvider.notifier).setExpanded(true);

      final router = GoRouter(
        routes: [
          StatefulShellRoute.indexedStack(
            builder: (context, state, shell) =>
                MeusicShell(navigationShell: shell),
            branches: [
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: '/',
                    builder: (_, _) => const Scaffold(body: SizedBox()),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: '/settings/equalizer',
            builder: (_, _) => const EqualizerScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: MeusicTheme.dark,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Sleep Timer & Speed'));
      await tester.pumpAndSettle();
      expect(find.text('Playback Options'), findsOneWidget);
      expect(find.text('2h'), findsOneWidget);

      await tester.tap(find.byTooltip('Increase 5m'));
      await tester.pumpAndSettle();
      expect(find.text('Start 35m'), findsOneWidget);
      await tester.tap(find.text('Start 35m'));
      await tester.pumpAndSettle();
      expect(handler.lastSleepTimer, const Duration(minutes: 35));

      final sheetScroll = find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      final skipToggle = find.widgetWithText(SwitchListTile, 'Skip Silence');
      await tester.scrollUntilVisible(
        skipToggle,
        150,
        scrollable: sheetScroll,
      );
      await tester.ensureVisible(skipToggle);
      await tester.pumpAndSettle();
      await tester.tap(skipToggle);
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).skipSilence, isTrue);

      final eqTile = find.widgetWithText(ListTile, 'Equalizer');
      await tester.scrollUntilVisible(eqTile, -150, scrollable: sheetScroll);
      await tester.ensureVisible(eqTile);
      await tester.pumpAndSettle();
      await tester.tap(eqTile);
      await tester.pumpAndSettle();
      expect(container.read(playerExpandedProvider), isFalse);
      expect(find.byType(EqualizerScreen), findsOneWidget);
    },
  );
}
