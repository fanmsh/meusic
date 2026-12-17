import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:meusic/audio/meusic_audio_handler.dart';
import 'package:meusic/core/utils/result.dart';
import 'package:meusic/data/db/meusic_database.dart';
import 'package:meusic/data/innertube/ytmusic_repository.dart';
import 'package:meusic/data/models/playlist_models.dart';
import 'package:meusic/data/models/queue_models.dart';
import 'package:meusic/data/models/settings_models.dart';
import 'package:meusic/data/models/track.dart';
import 'package:meusic/data/streaming/stream_resolver.dart';

class _Clock extends Fake implements Stopwatch {
  @override
  Duration elapsed = Duration.zero;
  @override
  int get elapsedMilliseconds => elapsed.inMilliseconds;
  @override
  void start() {}
}

class _Player extends Fake implements ja.AudioPlayer {
  final _errors = StreamController<ja.PlayerException>.broadcast(sync: true);
  final _states = StreamController<ja.PlayerState>.broadcast(sync: true);
  final loads = <(Uri, Duration?)>[];
  bool failPause = false;
  int pauses = 0;

  @override
  bool playing = false;
  @override
  Duration position = Duration.zero;
  @override
  double get speed => 1;
  @override
  Duration get bufferedPosition => position;
  @override
  Duration? get duration => const Duration(minutes: 3);
  @override
  ja.ProcessingState processingState = ja.ProcessingState.idle;
  @override
  Stream<ja.PlaybackEvent> get playbackEventStream => const Stream.empty();
  @override
  Stream<ja.PlayerState> get playerStateStream => _states.stream;
  @override
  Stream<ja.PlayerException> get errorStream => _errors.stream;
  @override
  Stream<Duration> createPositionStream({
    int steps = 800,
    Duration minPeriod = const Duration(milliseconds: 200),
    Duration maxPeriod = const Duration(milliseconds: 200),
  }) => const Stream.empty();

  @override
  Future<Duration?> setAudioSource(
    ja.AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    loads.add(((audioSource as ja.UriAudioSource).uri, initialPosition));
    position = initialPosition ?? Duration.zero;
    processingState = ja.ProcessingState.ready;
    return duration;
  }

  void emit(Duration at, ja.ProcessingState state) {
    position = at;
    processingState = state;
    _states.add(ja.PlayerState(playing, state));
  }

  void failAt(Duration at, ja.PlayerException error) {
    processingState = ja.ProcessingState.idle;
    position = at;
    _errors.add(error);
  }

  @override
  Future<void> play() async => playing = true;

  @override
  Future<void> pause() async {
    pauses++;
    playing = false;
    position = Duration.zero;
    if (failPause) throw StateError('Source already closed');
  }

  @override
  Future<void> stop() async => playing = false;
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> dispose() async {
    await _errors.close();
    await _states.close();
  }
}

class _Session extends Fake implements AudioSession {
  @override
  Stream<void> get becomingNoisyEventStream => const Stream.empty();
  @override
  Stream<AudioInterruptionEvent> get interruptionEventStream =>
      const Stream.empty();
  @override
  Future<void> configure(AudioSessionConfiguration configuration) async {}
  @override
  Future<bool> setActive(
    bool active, {
    AVAudioSessionSetActiveOptions? avAudioSessionSetActiveOptions,
    AndroidAudioFocusGainType? androidAudioFocusGainType,
    AndroidAudioAttributes? androidAudioAttributes,
    bool? androidWillPauseWhenDucked,
    AudioSessionConfiguration fallbackConfiguration =
        const AudioSessionConfiguration.music(),
  }) async => true;
}

class _Resolver extends Fake implements StreamResolver {
  int resolutions = 0;
  final invalidations = <(String, String?)>[];

  @override
  Future<Result<StreamLease>> resolve(
    Track track, {
    AudioQuality quality = AudioQuality.auto,
  }) async => Result.success(
    StreamLease(
      url: Uri.https('example.com', '/audio/${++resolutions}'),
      clientName: 'healthy-client',
      qualityLabel: 'Auto',
    ),
  );

  @override
  Future<bool> isRejected(StreamLease lease) async => false;

  @override
  Future<void> invalidateLease(String videoId, [String? failedClient]) async {
    invalidations.add((videoId, failedClient));
  }
}

class _Database extends Fake implements MeusicDatabase {
  _Database(this.saved);
  QueueCheckpoint? saved;
  int fullWrites = 0;
  final positionWrites = <int>[];
  final listens = <ListenEvent>[];

  @override
  Future<void> saveListenEvent(ListenEvent event) async => listens.add(event);

  @override
  Future<QueueCheckpoint?> loadQueueSnapshot() async => saved;
  @override
  Future<void> saveQueueSnapshot(
    QueueState state, {
    required int positionMs,
  }) async {
    fullWrites++;
    saved = (state: state, positionMs: positionMs);
  }

  @override
  Future<void> saveQueuePosition(int positionMs) async {
    positionWrites.add(positionMs);
  }
}

class _Catalog extends Fake implements YtMusicRepository {}

void main() {
  const savedAt = Duration(seconds: 3);
  final track = Track(id: 'remote', source: TrackSource.ytMusic, title: 'Song');
  late _Player player;
  late _Resolver resolver;
  late _Database db;
  late MeusicAudioHandler handler;
  late _Clock clock;

  setUp(() async {
    player = _Player();
    resolver = _Resolver();
    db = _Database((
      state: QueueState(
        currentIndex: 0,
        revision: 4,
        autoplayEnabled: false,
        entries: [QueueEntry(track: track, lane: QueueLane.user)],
      ),
      positionMs: savedAt.inMilliseconds,
    ));
    clock = _Clock();
    handler = MeusicAudioHandler(
      resolver,
      db,
      _Catalog(),
      player: player,
      clock: clock,
    );
    addTearDown(handler.dispose);
    await handler.initialize(session: _Session());
  });

  test(
    'refreshes a transient source error once, then Play reloads at failure',
    () async {
      final transient = ja.PlayerException(
        0,
        'Source error: SocketTimeoutException',
        null,
      );
      const firstAt = Duration(seconds: 12);
      const secondAt = Duration(seconds: 23);

      await handler.play();
      expect(player.loads.single.$2, savedAt);
      player.failAt(firstAt, transient);
      // A no-op queue command drains the serialized player-error callback.
      await handler.setAutoplay(false);
      expect(resolver.invalidations, [(track.id, null)]);
      expect(player.loads.map((load) => load.$2), [savedAt, firstAt]);
      expect(player.loads.last.$1, isNot(player.loads.first.$1));
      expect(handler.playbackState.value.playing, isTrue);

      player.failPause = true;
      player.failAt(secondAt, transient);
      await handler.setAutoplay(false);
      expect(resolver.invalidations, hasLength(1));
      expect(player.loads, hasLength(2));
      expect(player.pauses, 1);
      expect(handler.position, secondAt);
      expect(handler.duration, isNull);
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.error,
      );
      expect(
        handler.playbackState.value.errorMessage,
        'Playback paused due to a network error. Tap Play to retry.',
      );

      await handler.play();
      expect(player.loads.map((load) => load.$2), [savedAt, firstAt, secondAt]);
      expect(handler.playbackState.value.playing, isTrue);
    },
  );

  test(
    'starvation reloads at the playhead and retains accumulated listening time',
    () async {
      await handler.play();
      final entry = handler.queueState.currentEntry;
      void emit(int seconds, ja.ProcessingState state) {
        clock.elapsed = Duration(seconds: seconds);
        player.emit(savedAt + clock.elapsed, state);
      }

      for (var second = 0; second <= 12; second++) {
        emit(second, ja.ProcessingState.ready);
      }
      for (final second in [13, 15, 17]) {
        emit(second, ja.ProcessingState.buffering);
        if (second < 17) emit(second + 1, ja.ProcessingState.ready);
      }
      await handler.setAutoplay(false);
      expect(resolver.invalidations, [(track.id, 'healthy-client')]);
      expect(player.loads.map((load) => load.$2), [
        savedAt,
        const Duration(seconds: 20),
      ]);
      expect(player.loads.first.$1, isNot(player.loads.last.$1));
      expect(handler.queueState.currentEntry, same(entry));
      expect(handler.playbackState.value.playing, isTrue);
      expect(db.listens, isEmpty);

      for (var second = 18; second <= 30; second++) {
        emit(second, ja.ProcessingState.ready);
      }
      await handler.setAutoplay(false);
      expect(db.listens.single.heardMs, 25000);
    },
  );

  test(
    'restored queue checkpoints update position until the revision changes',
    () async {
      await handler.pause();
      expect(db.positionWrites, [savedAt.inMilliseconds]);
      expect(db.fullWrites, 0);

      await handler.cycleRepeat();
      expect(db.fullWrites, 1);
      expect(db.saved!.state.revision, 5);

      await handler.pause();
      expect(db.positionWrites, [
        savedAt.inMilliseconds,
        savedAt.inMilliseconds,
      ]);
      expect(db.fullWrites, 1);
    },
  );
}
