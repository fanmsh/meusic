import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:meusic/audio/meusic_audio_handler.dart';
import 'package:meusic/core/utils/result.dart';
import 'package:meusic/data/db/meusic_database.dart';
import 'package:meusic/data/innertube/ytmusic_repository.dart';
import 'package:meusic/data/models/catalog_models.dart';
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
  final _positions = StreamController<Duration>.broadcast(sync: true);
  final loads = <(Uri, Duration?)>[];
  final volumes = <double>[];
  final speeds = <double>[];
  final pitches = <double>[];
  final skipSilences = <bool>[];
  bool failPause = false;
  int pauses = 0;
  int stops = 0;
  Duration? trackDuration = const Duration(minutes: 3);

  @override
  bool playing = false;
  @override
  Duration position = Duration.zero;
  @override
  double get speed => speeds.isEmpty ? 1 : speeds.last;
  @override
  Duration get bufferedPosition => position;
  @override
  Duration? get duration => trackDuration;
  @override
  int? androidAudioSessionId = 77;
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
  }) => _positions.stream;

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

  void emitTick(Duration at) {
    position = at;
    _positions.add(at);
  }

  void failAt(Duration at, ja.PlayerException error) {
    processingState = ja.ProcessingState.idle;
    position = at;
    _errors.add(error);
  }

  @override
  Future<void> play() async {
    playing = true;
    processingState = ja.ProcessingState.ready;
  }

  @override
  Future<void> pause() async {
    pauses++;
    playing = false;
    position = Duration.zero;
    if (failPause) throw StateError('Source already closed');
  }

  @override
  Future<void> stop() async {
    stops++;
    playing = false;
    processingState = ja.ProcessingState.idle;
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    this.position = position ?? Duration.zero;
  }

  @override
  Future<void> setVolume(double volume) async => volumes.add(volume);

  @override
  Future<void> setSpeed(double speed) async => speeds.add(speed);

  @override
  Future<void> setPitch(double pitch) async => pitches.add(pitch);

  @override
  Future<void> setSkipSilenceEnabled(bool enabled) async =>
      skipSilences.add(enabled);

  @override
  Future<void> dispose() async {
    await _errors.close();
    await _states.close();
    await _positions.close();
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

class _Catalog extends Fake implements YtMusicRepository {
  @override
  Future<Result<BrowsePage>> radio(
    String videoId, {
    String? playlistId,
    String? continuation,
  }) async => Success(BrowsePage());
}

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

  group('Phase 1 playback controls & dual-player crossfade', () {
    final trackA = Track(
      id: 'track-a',
      source: TrackSource.ytMusic,
      title: 'First Track',
      durationMs: 10000,
    );
    final trackB = Track(
      id: 'track-b',
      source: TrackSource.ytMusic,
      title: 'Second Track',
      durationMs: 10000,
    );

    test(
      'equal-power crossfade swaps active player, ramps sin/cos gains, and stops outgoing',
      () async {
        final p1 = _Player()..trackDuration = const Duration(seconds: 10);
        final p2 = _Player()..trackDuration = const Duration(seconds: 10);
        final dualHandler = MeusicAudioHandler(
          resolver,
          _Database(null),
          _Catalog(),
          player: p1,
          standbyPlayer: p2,
          crossfadeStep: const Duration(milliseconds: 20),
          clock: _Clock(),
        );
        addTearDown(dualHandler.dispose);
        await dualHandler.initialize(session: _Session());
        await dualHandler.setCrossfadeSeconds(2);
        await dualHandler.setQueueAndPlay([trackA, trackB]);
        expect(p1.playing, isTrue);
        expect(p2.loads, isEmpty);

        // Trigger crossfade near the end (remaining = 600ms <= 2s).
        p1.emitTick(const Duration(milliseconds: 9400));
        await Future<void>.delayed(const Duration(milliseconds: 140));
        expect(dualHandler.queueState.currentEntry?.track.id, 'track-b');
        expect(p2.loads, hasLength(1));
        expect(p2.playing, isTrue);
        expect(p1.playing, isTrue);

        // Wait for equal-power crossfade completion.
        await Future<void>.delayed(const Duration(milliseconds: 700));
        expect(p1.stops, greaterThanOrEqualTo(1));
        expect(p1.playing, isFalse);
        expect(p2.playing, isTrue);
        expect(p2.volumes.last, closeTo(1.0, 0.02));
        expect(p1.volumes.last, closeTo(0.0, 0.05));
        // Mid-ramp volumes satisfy equal-power sin/cos envelope (> 0.5 at mid).
        final midIn = p2.volumes[p2.volumes.length ~/ 2];
        final midOut = p1.volumes[p1.volumes.length ~/ 2];
        expect(math.pow(midIn, 2) + math.pow(midOut, 2), closeTo(1.0, 0.25));
      },
    );

    test(
      'seek mid-crossfade cancels outgoing fade and restores active gain to 1.0',
      () async {
        final p1 = _Player()..trackDuration = const Duration(seconds: 10);
        final p2 = _Player()..trackDuration = const Duration(seconds: 10);
        final dualHandler = MeusicAudioHandler(
          resolver,
          _Database(null),
          _Catalog(),
          player: p1,
          standbyPlayer: p2,
          crossfadeStep: const Duration(milliseconds: 25),
          clock: _Clock(),
        );
        addTearDown(dualHandler.dispose);
        await dualHandler.initialize(session: _Session());
        await dualHandler.setCrossfadeSeconds(2);
        await dualHandler.setQueueAndPlay([trackA, trackB]);

        p1.emitTick(const Duration(seconds: 9));
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(dualHandler.queueState.currentEntry?.track.id, 'track-b');
        expect(p1.playing, isTrue);

        await dualHandler.seek(const Duration(seconds: 3));
        expect(p1.playing, isFalse);
        expect(p2.playing, isTrue);
        expect(p2.position, const Duration(seconds: 3));
        expect(p2.volumes.last, closeTo(1.0, 0.01));
      },
    );

    test('repeat-one suppresses dual-player crossfade', () async {
      final p1 = _Player()..trackDuration = const Duration(seconds: 10);
      final p2 = _Player()..trackDuration = const Duration(seconds: 10);
      final dualHandler = MeusicAudioHandler(
        resolver,
        _Database(null),
        _Catalog(),
        player: p1,
        standbyPlayer: p2,
        crossfadeStep: const Duration(milliseconds: 20),
        clock: _Clock(),
      );
      addTearDown(dualHandler.dispose);
      await dualHandler.initialize(session: _Session());
      await dualHandler.setCrossfadeSeconds(4);
      await dualHandler.setRepeatMode(AudioServiceRepeatMode.one);
      await dualHandler.setQueueAndPlay([trackA, trackB]);

      p1.emitTick(const Duration(seconds: 8));
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(dualHandler.queueState.currentEntry?.track.id, 'track-a');
      expect(p2.loads, isEmpty);
    });

    test('speed, pitch, and skip silence propagate to both players', () async {
      final p1 = _Player();
      final p2 = _Player();
      final dualHandler = MeusicAudioHandler(
        resolver,
        _Database(null),
        _Catalog(),
        player: p1,
        standbyPlayer: p2,
        clock: _Clock(),
      );
      addTearDown(dualHandler.dispose);
      await dualHandler.initialize(session: _Session());
      await dualHandler.setSpeed(1.25);
      await dualHandler.setPitch(0.85);
      await dualHandler.setSkipSilence(true);

      expect(p1.speeds.last, 1.25);
      expect(p2.speeds.last, 1.25);
      expect(p1.pitches.last, 0.85);
      expect(p2.pitches.last, 0.85);
      expect(p1.skipSilences.last, isTrue);
      expect(p2.skipSilences.last, isTrue);
    });

    test(
      'sleep timer supports up to 12 hours, fades out cleanly, and cancels safely',
      () async {
        await handler.play();
        handler.setSleepTimer(const Duration(minutes: 720));
        expect(handler.sleepTimerState.mode, SleepTimerMode.duration);
        expect(handler.sleepTimerState.remaining!.inMinutes, greaterThanOrEqualTo(719));
        handler.cancelSleepTimer();
        expect(handler.sleepTimerState.mode, SleepTimerMode.inactive);

        handler.setSleepTimer(const Duration(milliseconds: 240));
        await Future<void>.delayed(const Duration(milliseconds: 900));
        expect(player.playing, isFalse);
        expect(handler.sleepTimerState.mode, SleepTimerMode.inactive);
      },
    );
  });
}
