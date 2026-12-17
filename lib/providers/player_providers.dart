import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../audio/meusic_audio_handler.dart';
import '../core/theme/artwork_palette.dart';
import '../core/utils/audio_effects.dart';
import '../data/models/queue_models.dart';
import '../data/models/settings_models.dart';
import '../data/models/track.dart';
import '../data/streaming/stream_resolver.dart';
import 'artwork_providers.dart';
import 'core_providers.dart';
import 'room_providers.dart';

final _mobileNetworkProvider = StreamProvider<bool>((ref) {
  if (!Platform.isAndroid) return Stream.value(false);
  return const EventChannel('com.meusic.app/mobile_network')
      .receiveBroadcastStream()
      .map((event) => event == true)
      .distinct();
});

final audioHandlerProvider = FutureProvider<MeusicAudioHandler>((ref) async {
  ref.listen(_mobileNetworkProvider, (_, _) {});
  final resolver = ref.watch(streamResolverProvider.future);
  final catalog = ref.watch(catalogRepositoryProvider.future);
  final db = ref.watch(databaseProvider.future);
  final streamResolver = await resolver;
  final database = await db;
  final repo = await catalog;
  final handler = await AudioService.init(
    builder: () => MeusicAudioHandler(
      streamResolver,
      database,
      repo,
      quality: () {
        if (!ref.mounted) return AudioQuality.auto;
        final settings = ref.read(settingsProvider);
        return ref.read(_mobileNetworkProvider).value == true
            ? settings.mobileQuality
            : settings.wifiQuality;
      },
      recordListening: () =>
          ref.mounted && ref.read(settingsProvider).listeningHistoryEnabled,
    ),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.meusic.app.playback',
      androidNotificationChannelName: 'Meusic playback',
      androidStopForegroundOnPause: false,
    ),
  );
  await handler.initialize();
  if (!ref.mounted) {
    await handler.dispose();
    throw StateError('Audio handler provider disposed.');
  }
  ref.onDispose(() => unawaited(handler.dispose()));
  ref.listen(
    meAndUServiceProvider,
    (_, room) => handler.bindRoom(room),
    fireImmediately: true,
  );
  void apply(Future<void> Function() command) {
    unawaited(
      command().then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  ref.listen(
    settingsProvider.select((s) => s.autoplayEnabled),
    (_, enabled) => apply(() => handler.setAutoplay(enabled)),
    fireImmediately: true,
  );
  ref.listen(
    settingsProvider.select((s) => s.loudnessNormalization),
    (_, enabled) => apply(() => handler.setLoudnessNormalization(enabled)),
    fireImmediately: true,
  );
  ref.listen(
    settingsProvider.select((s) => s.playbackSpeed),
    (_, speed) => apply(() => handler.setSpeed(speed)),
    fireImmediately: true,
  );
  ref.listen(
    settingsProvider.select((s) => s.playbackPitch),
    (_, pitch) => apply(() => handler.setPitch(pitch)),
    fireImmediately: true,
  );
  ref.listen(
    settingsProvider.select((s) => s.skipSilence),
    (_, enabled) => apply(() => handler.setSkipSilence(enabled)),
    fireImmediately: true,
  );
  ref.listen(
    settingsProvider.select((s) => s.crossfadeSeconds),
    (_, seconds) => apply(() => handler.setCrossfadeSeconds(seconds)),
    fireImmediately: true,
  );
  ref.listen(
    settingsProvider.select(
      (s) => (enabled: s.equalizerEnabled, gains: s.equalizerBandGainsDb),
    ),
    (_, eq) => apply(
      () => handler.setEqualizer(enabled: eq.enabled, bandGainsDb: eq.gains),
    ),
    fireImmediately: true,
  );
  return handler;
});

final queueStateProvider = StreamProvider<QueueState>((ref) async* {
  yield* (await ref.watch(audioHandlerProvider.future)).queueStates;
});
final currentTrackProvider = Provider<Track?>(
  (ref) =>
      ref.watch(queueStateProvider.select((q) => q.value?.currentEntry))?.track,
);
final upcomingProvider = Provider<List<QueueEntry>>((ref) {
  final queue = ref.watch(queueStateProvider).value;
  return queue == null
      ? const []
      : List.unmodifiable(queue.entries.skip(queue.currentIndex + 1));
});

final playbackStateProvider = StreamProvider<PlaybackState>((ref) async* {
  yield* (await ref.watch(audioHandlerProvider.future)).playbackState;
});
final playingProvider = Provider<bool>(
  (ref) =>
      ref.watch(playbackStateProvider.select((s) => s.value?.playing ?? false)),
);
final processingStateProvider = Provider<AudioProcessingState>(
  (ref) => ref.watch(
    playbackStateProvider.select(
      (s) => s.value?.processingState ?? AudioProcessingState.idle,
    ),
  ),
);
final positionProvider = StreamProvider.autoDispose<Duration>((ref) async* {
  final handler = await ref.watch(audioHandlerProvider.future);
  yield handler.position;
  final positions = StreamController<Duration>();
  final audio = handler.positions.listen(
    positions.add,
    onError: positions.addError,
  );
  final state = handler.playbackState.listen(
    (state) => positions.add(state.updatePosition),
  );
  try {
    yield* positions.stream.distinct();
  } finally {
    await audio.cancel();
    await state.cancel();
    unawaited(positions.close());
  }
});

final artworkPaletteProvider = FutureProvider.autoDispose
    .family<ArtworkPalette, String?>((ref, url) async {
      if (url == null || url.isEmpty) return ArtworkPalette.fallback;
      final image = await ref.watch(artworkSourceProvider(url).future);
      return image == null
          ? ArtworkPalette.fallback
          : ArtworkPaletteExtractor.fromImageProvider(image);
    });

final activeLeaseProvider = StreamProvider.autoDispose<StreamLease?>((
  ref,
) async* {
  yield* (await ref.watch(audioHandlerProvider.future)).leaseStream;
});
final sleepTimerProvider = StreamProvider.autoDispose<SleepTimerState>((
  ref,
) async* {
  yield* (await ref.watch(audioHandlerProvider.future)).sleepTimerStream;
});
final equalizerInfoProvider =
    StreamProvider.autoDispose<EqualizerParametersInfo>((ref) async* {
      final handler = await ref.watch(audioHandlerProvider.future);
      yield await handler.readEqualizerInfo();
      yield* handler.equalizerUpdates;
    });
final playbackErrorsProvider = StreamProvider.autoDispose<String>((ref) async* {
  yield* (await ref.watch(audioHandlerProvider.future)).errors;
});
final playerExpandedProvider = NotifierProvider<PlayerExpandedController, bool>(
  PlayerExpandedController.new,
);

class PlayerExpandedController extends Notifier<bool> {
  @override
  bool build() => false;
  void setExpanded(bool expanded) => state = expanded;
}
