import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:uuid/uuid.dart';

import '../core/utils/audio_effects.dart';
import '../core/utils/formatters.dart';
import '../core/utils/result.dart';
import '../data/db/meusic_database.dart';
import '../data/innertube/ytmusic_repository.dart';
import '../data/models/playlist_models.dart';
import '../data/models/queue_models.dart';
import '../data/models/settings_models.dart';
import '../data/models/track.dart';
import '../data/room/me_and_u_service.dart';
import '../data/streaming/stream_resolver.dart';
import 'queue_reducer.dart';
import 'stream_starvation_detector.dart';

enum SleepTimerMode { inactive, duration, endOfTrack }

typedef SleepTimerState = ({SleepTimerMode mode, Duration? remaining});

typedef _Lookahead = ({
  String entryId,
  AudioQuality quality,
  StreamLease lease,
});

class _PlayerSlot {
  _PlayerSlot({required this.id, required this.player, this.equalizer});

  final int id;
  final ja.AudioPlayer player;
  final ja.AndroidEqualizer? equalizer;
}

class MeusicAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  MeusicAudioHandler(
    this._resolver,
    this._db,
    this._catalog, {
    ja.AudioPlayer? player,
    ja.AudioPlayer? standbyPlayer,
    ja.AndroidEqualizer? activeEqualizer,
    ja.AndroidEqualizer? standbyEqualizer,
    this._crossfadeStep = const Duration(milliseconds: 50),
    AudioQuality Function()? quality,
    bool Function()? recordListening,
    QueueReducer? reducer,
    Stopwatch? clock,
  }) : _quality = quality ?? _defaultQuality,
       _recordListening = recordListening ?? _yes,
       _reducer = reducer ?? const QueueReducer(),
       _clock = (clock ?? Stopwatch())..start() {
    final primaryEq =
        activeEqualizer ??
        (player == null && Platform.isAndroid ? ja.AndroidEqualizer() : null);
    _slotA = _PlayerSlot(
      id: 0,
      player: player ?? _buildPlayer(primaryEq),
      equalizer: primaryEq,
    );
    if (standbyPlayer != null) {
      _slotB = _PlayerSlot(
        id: 1,
        player: standbyPlayer,
        equalizer: standbyEqualizer,
      );
    } else if (player == null) {
      final secondaryEq =
          standbyEqualizer ??
          (Platform.isAndroid ? ja.AndroidEqualizer() : null);
      _slotB = _PlayerSlot(
        id: 1,
        player: _buildPlayer(secondaryEq),
        equalizer: secondaryEq,
      );
    } else {
      _slotB = null;
    }
    _active = _slotA;
  }

  static ja.AudioPlayer _buildPlayer(ja.AndroidEqualizer? equalizer) =>
      ja.AudioPlayer(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
        audioPipeline: equalizer == null
            ? null
            : ja.AudioPipeline(
                androidAudioEffects: <ja.AndroidAudioEffect>[equalizer],
              ),
      );

  final StreamResolver _resolver;
  final MeusicDatabase _db;
  final YtMusicRepository _catalog;
  late final _PlayerSlot _slotA;
  late final _PlayerSlot? _slotB;
  late _PlayerSlot _active;
  final Duration _crossfadeStep;
  ja.AudioPlayer get _player => _active.player;
  _PlayerSlot? get _standby {
    final secondary = _slotB;
    if (secondary == null) return null;
    return identical(_active, _slotA) ? secondary : _slotA;
  }

  Iterable<_PlayerSlot> get _slots => <_PlayerSlot>[_slotA, ?_slotB];
  final AudioQuality Function() _quality;
  final bool Function() _recordListening;
  final QueueReducer _reducer;
  static AudioQuality _defaultQuality() => AudioQuality.auto;
  static bool _yes() => true;
  final _queueUpdates = StreamController<QueueState>.broadcast();
  final _subscriptions = <StreamSubscription<Object?>>[];
  final Stopwatch _clock;
  final _starvation = StreamStarvationDetector();
  int _sourceGeneration = 0;

  QueueState _queue = QueueState();
  QueueState get queueState => _queue;
  Stream<QueueState> get queueStates => Stream.multi((listener) {
    final subscription = _queueUpdates.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = subscription.cancel;
    listener.add(_queue);
  }, isBroadcast: true);

  final _positions = StreamController<Duration>.broadcast();
  Stream<Duration> get positions => _positions.stream;
  Duration get position => !_loaded ? _resumePosition : _player.position;

  Future<void> _tail = Future.value();
  AudioSession? _session;
  StreamLease? _lease;
  final _leases = StreamController<StreamLease?>.broadcast();
  final _sleepUpdates = StreamController<SleepTimerState>.broadcast();
  final _equalizerUpdates =
      StreamController<EqualizerParametersInfo>.broadcast();
  final _errors = StreamController<String>.broadcast();
  DateTime? _sleepDeadline;
  Timer? _sleepTicker;

  StreamLease? get currentLease => _lease;
  Stream<StreamLease?> get leaseStream =>
      _withCurrent(_leases, () => currentLease);
  Stream<SleepTimerState> get sleepTimerStream =>
      _withCurrent(_sleepUpdates, () => sleepTimerState);
  Stream<EqualizerParametersInfo> get equalizerUpdates =>
      _equalizerUpdates.stream;
  Stream<String> get errors => _errors.stream;
  double get speed => _player.speed;
  double get pitch => _pitch;
  bool get skipSilence => _skipSilence;
  int get crossfadeSeconds => _crossfadeSeconds;
  int? get androidAudioSessionId =>
      _loaded ? _player.androidAudioSessionId : null;
  bool get loudnessNormalization => _normalization;
  Duration? get duration => _loaded ? _player.duration : null;
  SleepTimerState get sleepTimerState {
    final deadline = _sleepDeadline;
    final remaining = deadline?.difference(DateTime.now());
    return (
      mode: _sleepAtEnd
          ? SleepTimerMode.endOfTrack
          : deadline == null
          ? SleepTimerMode.inactive
          : SleepTimerMode.duration,
      remaining: remaining == null
          ? null
          : remaining.isNegative
          ? Duration.zero
          : remaining,
    );
  }

  Stream<T> _withCurrent<T>(
    StreamController<T> controller,
    T Function() read,
  ) => Stream.multi((listener) {
    final sub = controller.stream.listen(listener.add, onDone: listener.close);
    listener.onCancel = sub.cancel;
    listener.add(read());
  }, isBroadcast: true);

  void _setLease(StreamLease? lease) {
    if (identical(_lease, lease)) return;
    _lease = lease;
    _leases.add(lease);
  }

  _Lookahead? _lookahead;
  (String, AudioQuality)? _lookaheadAttempt;
  String? _radioAttempt;
  int _radioGeneration = 0;
  String? _playId;
  DateTime? _startedAt;
  int _heard = 0, _lastSampleAt = 0;
  bool _counted = false, _wasAudible = false;
  bool _loaded = false,
      _recovering = false,
      _recovered = false,
      _completionQueued = false;
  bool _fading = false, _sleepAtEnd = false, _resumeAfterFocus = false;
  bool _normalization = false, _disposed = false, _desiredPlaying = false;
  double _duck = 1, _gain = 1, _fade = 1, _crossfadeGain = 1;
  double _crossfadeOutGain = 1, _crossfadeOutTrackGain = 1;
  double _speed = 1.0, _pitch = 1.0;
  bool _skipSilence = false, _eqEnabled = false;
  int _crossfadeSeconds = 0;
  List<double> _eqBandGainsDb = const <double>[];
  _PlayerSlot? _crossfadeOut;
  Timer? _crossfadeTimer;
  int _crossfadeGeneration = 0;
  String? _crossfadeAttemptKey;
  bool get _crossfading => _crossfadeOut != null || _crossfadeTimer != null;
  int _sleepGeneration = 0;
  Duration _resumePosition = Duration.zero;
  Timer? _sleepTimer, _checkpointTimer;
  int? _persistedRevision;
  bool _checkpointQueued = false;
  MeAndUService? _room;
  StreamSubscription<RoomCommand>? _roomSub;
  final _roomListeners = <StreamSubscription<Object?>>[];

  Future<void> initialize({AudioSession? session}) async {
    _session = session ?? await AudioSession.instance;
    await _session!.configure(const AudioSessionConfiguration.music());
    _subscriptions.add(
      _session!.becomingNoisyEventStream.listen((_) => unawaited(pause())),
    );
    _subscriptions.add(
      _session!.interruptionEventStream.listen(_handleInterruption),
    );
    for (final slot in _slots) {
      _bindSlot(slot);
    }
    _checkpointTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_loaded && _player.playing && !_checkpointQueued) {
        _checkpointQueued = true;
        _post(() async {
          try {
            await _checkpoint();
          } finally {
            _checkpointQueued = false;
          }
        });
      }
    });
    final saved = await _db.loadQueueSnapshot();
    if (saved != null) {
      _assign(_reducer.restoreFromSnapshot(saved.state));
      _persistedRevision = _queue.revision;
      _resumePosition = Duration(milliseconds: max(0, saved.positionMs));
      _publish();
    }
  }

  void _bindSlot(_PlayerSlot slot) {
    _subscriptions.add(
      slot.player.playbackEventStream.listen((_) {
        if (identical(_active, slot)) _publish();
      }),
    );
    _subscriptions.add(
      slot.player.playerStateStream.listen((value) {
        if (!identical(_active, slot)) return;
        _sample();
        _watchStarvation(value);
        if (value.processingState == ja.ProcessingState.completed &&
            _loaded &&
            !_completionQueued) {
          _completionQueued = true;
          final instance = _playId;
          _post(() async {
            if (_playId == instance && _loaded) await _completeTrack();
          });
        }
        _publish();
      }),
    );
    _subscriptions.add(
      slot.player.errorStream.listen((error) {
        if (identical(_crossfadeOut, slot)) {
          final gen = _crossfadeGeneration;
          _post(() => _finishCrossfade(gen));
          return;
        }
        if (!identical(_active, slot) || !_loaded) return;
        final affected = _lease;
        final instance = _playId;
        _post(() async {
          if (_loaded && _playId == instance && identical(_lease, affected)) {
            await _onPlayerError(error);
          }
        });
      }),
    );
    _subscriptions.add(
      slot.player
          .createPositionStream(
            minPeriod: const Duration(milliseconds: 200),
            maxPeriod: const Duration(milliseconds: 200),
          )
          .listen((pos) {
            if (!identical(_active, slot)) return;
            _positions.add(pos);
            _tick(pos);
          }),
    );
  }

  Future<void> _serial(Future<void> Function() command) {
    final next = _tail.then((_) async {
      if (!_disposed) await command();
    });
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  void _post(Future<void> Function() command) {
    unawaited(
      _serial(command).then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  MediaItem _item(QueueEntry e) {
    final uri = Uri.tryParse(e.track.artworkUrl ?? '');
    return MediaItem(
      id: e.entryId,
      title: e.track.title,
      artist: MeusicFormatters.artistList(e.track.artists),
      album: e.track.album?.title,
      artUri: uri?.hasScheme == true ? uri : null,
      duration: e.track.durationMs == null
          ? null
          : Duration(milliseconds: e.track.durationMs!),
      extras: {'trackId': e.track.id},
    );
  }

  void _assign(QueueState state) {
    if (identical(_queue, state)) return;
    _queue = state;
    queue.add(_queue.entries.map(_item).toList());
    final entry = _queue.currentEntry;
    if (mediaItem.value?.id != entry?.entryId) {
      mediaItem.add(entry == null ? null : _item(entry));
    }
    _queueUpdates.add(state);
    _publish();
  }

  void _publish({String? failure}) {
    if (failure != null) _errors.add(failure);
    final playing = _loaded && _player.playing && _desiredPlaying;
    final status = switch (_player.processingState) {
      ja.ProcessingState.idle => AudioProcessingState.idle,
      ja.ProcessingState.loading => AudioProcessingState.loading,
      ja.ProcessingState.buffering => AudioProcessingState.buffering,
      ja.ProcessingState.ready => AudioProcessingState.ready,
      ja.ProcessingState.completed => AudioProcessingState.completed,
    };
    final old = playbackState.value;
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          playing ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        androidCompactActionIndices: const [0, 1, 2],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        processingState: failure == null ? status : AudioProcessingState.error,
        playing: playing,
        updatePosition: position,
        bufferedPosition: _loaded ? _player.bufferedPosition : Duration.zero,
        speed: _player.speed,
        queueIndex: _queue.currentIndex < 0 ? null : _queue.currentIndex,
        repeatMode: switch (_queue.repeatMode) {
          RepeatMode.off => AudioServiceRepeatMode.none,
          RepeatMode.one => AudioServiceRepeatMode.one,
          RepeatMode.all => AudioServiceRepeatMode.all,
        },
        shuffleMode: _queue.shuffleEnabled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
        errorCode: failure == null ? null : old.errorCode ?? 1,
        errorMessage: failure,
      ),
    );
  }

  Future<void> setQueueAndPlay(Iterable<Track> tracks, {int index = 0}) =>
      _serial(() async {
        await _change(
          _reducer.setQueueAndPlay(
            _queue,
            tracks,
            index: index,
            seed: Random().nextInt(1 << 31),
          ),
          playNow: true,
        );
      });
  Future<void> playNext(Iterable<Track> tracks) =>
      _edit((s) => _reducer.playNext(s, tracks));
  Future<void> addTracks(Iterable<Track> tracks) =>
      _edit((s) => _reducer.addToQueue(s, tracks));
  Future<void> removeAt(int index) => _edit((s) => _reducer.removeAt(s, index));
  Future<void> reorder(int from, int to) =>
      _edit((s) => _reducer.reorder(s, from, to));
  Future<void> undoUpcomingRemoval(QueueEntry entry, {required int index}) =>
      _edit((s) => _reducer.restoreUpcomingEntry(s, entry, index));
  Future<void> removeUpcomingEntry(String id) => _edit((s) {
    final index = s.entries.indexWhere((entry) => entry.entryId == id);
    return index > s.currentIndex ? _reducer.removeAt(s, index) : s;
  });
  Future<void> clearUpcoming() => _serial(() async {
    _invalidateCrossfadePrep();
    _radioGeneration++;
    _radioAttempt = _queue.currentEntry?.entryId;
    _assign(_reducer.clearUpcoming(_queue));
    _sendRoom(RoomPlaybackAction.syncQueue);
    await _checkpoint();
  });
  Future<void> restoreUndo(QueueState before) =>
      _edit((s) => _reducer.restoreUndo(s, before));
  Future<void> setAutoplay(bool enabled) =>
      _edit((s) => _reducer.setAutoplay(s, enabled));
  Future<void> toggleShuffle() =>
      _edit((s) => _reducer.toggleShuffle(s, seed: Random().nextInt(1 << 31)));
  Future<void> cycleRepeat() => _edit(_reducer.cycleRepeat);

  Future<void> _edit(QueueState Function(QueueState) reduce) =>
      _serial(() async {
        final next = reduce(_queue);
        if (identical(next, _queue)) return;
        if (next.currentEntry?.entryId != _queue.currentEntry?.entryId) {
          await _change(next, playNow: _desiredPlaying);
        } else {
          _invalidateCrossfadePrep();
          _assign(next);
          _sendRoom(RoomPlaybackAction.syncQueue);
          _topUp();
          await _checkpoint();
        }
      });

  Future<void> _change(
    QueueState state, {
    required bool playNow,
    Duration at = Duration.zero,
  }) async {
    _sample();
    await _cancelCrossfade();
    _loaded = false;
    _desiredPlaying = false;
    _resumePosition = at;
    _setLease(null);
    _playId = null;
    _completionQueued = false;
    _recovered = false;
    _radioAttempt = null;
    _radioGeneration++;
    await _player.stop();
    _assign(state);
    await _checkpoint();
    final entry = _queue.currentEntry;
    if (entry == null) return;
    _desiredPlaying = playNow;
    if (playNow) await _load(entry, at);
    _sendRoom(RoomPlaybackAction.changeTrack);
    _topUp();
  }

  Future<void> _load(
    QueueEntry entry,
    Duration at, {
    bool recovery = false,
  }) async {
    _resetStarvation(newPlay: !recovery);
    if (!recovery) {
      _playId = const Uuid().v4();
      _startedAt = DateTime.now();
      _heard = 0;
      _counted = false;
      _wasAudible = false;
    }
    final quality = _quality();
    final ahead = _lookahead;
    _lookahead = null;
    _lookaheadAttempt = null;
    try {
      final lease =
          !recovery &&
              ahead != null &&
              ahead.entryId == entry.entryId &&
              ahead.quality == quality &&
              !_expired(ahead.lease, grace: const Duration(seconds: 30))
          ? ahead.lease
          : (await _resolver.resolve(
              entry.track,
              quality: quality,
            )).fold((value) => value, (e) => throw e);
      _setLease(lease);
      _gain = _normalize(lease);
      _fade = 1;
      _crossfadeGain = 1;
      await _applyVolume();
      await _loadSourceOnSlot(_active, lease, initialPosition: at);
      _completionQueued = false;
      _resetStarvation();
      _loaded = true;
      if (_desiredPlaying) await _resume();
      _publish();
    } on Exception catch (error) {
      if (!recovery && await _tryRecover(error, at)) return;
      _loaded = false;
      _desiredPlaying = false;
      _setLease(null);
      _publish(
        failure: error is MeusicFailure
            ? error.message
            : 'Could not play this track.',
      );
    }
  }

  void _resetStarvation({bool newPlay = false}) {
    _sourceGeneration++;
    _starvation.reset(_clock.elapsed, newPlay: newPlay);
  }

  void _watchStarvation(ja.PlayerState state) {
    final entry = _queue.currentEntry;
    final lease = _lease;
    if (entry == null ||
        entry.track.source != TrackSource.ytMusic ||
        lease == null ||
        lease.isLocal) {
      return;
    }
    if (!_starvation.observe(
      now: _clock.elapsed,
      position: position,
      buffering: state.processingState == ja.ProcessingState.buffering,
      loaded: _loaded,
      playing: state.playing && _desiredPlaying,
    )) {
      return;
    }
    final generation = _sourceGeneration;
    _post(() async {
      if (_sourceGeneration != generation ||
          !_loaded ||
          !_desiredPlaying ||
          _recovering ||
          _completionQueued ||
          !identical(_lease, lease) ||
          _queue.currentEntry?.entryId != entry.entryId) {
        return;
      }
      await _resolver.invalidateLease(entry.track.id, lease.clientName);
      final at = position;
      _sample();
      _wasAudible = false;
      _resumePosition = at;
      _loaded = false;
      await _load(entry, at, recovery: true);
      if (!_loaded) await _player.pause();
    });
  }

  Future<void> _seekSource(Duration target) {
    _resetStarvation();
    return _player.seek(target);
  }

  bool _expired(StreamLease lease, {Duration grace = Duration.zero}) =>
      lease.expiresAt?.isAfter(DateTime.now().add(grace)) == false;

  bool _denied(Object error) {
    if (error is ja.PlayerException && const {403, 410}.contains(error.code)) {
      return true;
    }
    final message = error is ja.PlayerException
        ? error.message
        : error.toString();
    return RegExp(
      r'\b(?:403|410|expired)\b',
      caseSensitive: false,
    ).hasMatch(message ?? '');
  }

  bool _isTransientSourceError(Object error) {
    if (error is ja.PlayerException && error.code == 0) return true;
    final message = error is ja.PlayerException
        ? error.message
        : error.toString();
    return RegExp(
      r'timeout|timed out|source error|socket|connection|unable to connect|reset',
      caseSensitive: false,
    ).hasMatch(message ?? '');
  }

  Future<bool> _tryRecover(Object error, Duration at) async {
    final lease = _lease;
    final entry = _queue.currentEntry;
    if (_recovering ||
        _recovered ||
        lease == null ||
        lease.isLocal ||
        entry == null) {
      return false;
    }
    final expired = _expired(lease);
    final transient = _isTransientSourceError(error);
    final rejected =
        _denied(error) ||
        (!expired &&
            error is ja.PlayerException &&
            await _resolver.isRejected(lease));
    if (!expired && !rejected && !transient) return false;
    _recovering = _recovered = true;
    _loaded = false;
    _resumePosition = at;
    try {
      await _resolver.invalidateLease(
        entry.track.id,
        rejected ? lease.clientName : null,
      );
      await _load(entry, at, recovery: true);
      return _loaded;
    } on Exception {
      return false;
    } finally {
      _recovering = false;
    }
  }

  Future<void> _onPlayerError(ja.PlayerException error) async {
    if (!_loaded) return;
    final resumeAt = position;
    if (!await _tryRecover(error, resumeAt)) {
      _loaded = false;
      _resumePosition = resumeAt;
      _desiredPlaying = false;
      try {
        await _player.pause();
      } catch (_) {
        // The player may already have torn down the failed source.
      }
      _publish(
        failure: 'Playback paused due to a network error. Tap Play to retry.',
      );
    }
  }

  Future<void> _resume() async {
    if (await _session?.setActive(true) == false) {
      _desiredPlaying = false;
      return;
    }
    unawaited(
      _player.play().then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  @override
  Future<void> play() => _serial(() async {
    if (_queue.currentEntry == null) {
      final first = _reducer.next(_queue);
      if (!identical(first, _queue)) await _change(first, playNow: true);
      return;
    }
    _desiredPlaying = true;
    if (!_loaded) {
      await _load(_queue.currentEntry!, _resumePosition);
    } else if (_player.processingState == ja.ProcessingState.completed) {
      await _change(
        _queue.copyWith(revision: _queue.revision + 1),
        playNow: true,
      );
    } else if (_lease case final lease? when _expired(lease)) {
      if (!await _tryRecover(const ExpiredLeaseFailure(), position)) {
        _publish(failure: 'Stream lease expired.');
        return;
      }
    } else {
      await _resume();
    }
    _sendRoom(RoomPlaybackAction.play);
    _topUp();
  });

  Future<void> _pause({required bool manual}) async {
    if (manual) _resumeAfterFocus = false;
    _sample();
    await _cancelCrossfade();
    _desiredPlaying = false;
    await _player.pause();
    _publish();
    _sendRoom(RoomPlaybackAction.pause);
    await _checkpoint();
  }

  @override
  Future<void> pause() => _serial(() => _pause(manual: true));

  @override
  Future<void> seek(Duration position) => _serial(() async {
    await _cancelCrossfade();
    final target = position < Duration.zero ? Duration.zero : position;
    _sample();
    _resumePosition = target;
    if (_loaded) {
      final duration = _player.duration;
      await _seekSource(
        duration != null && duration < target ? duration : target,
      );
    }
    _publish();
    _sendRoom(RoomPlaybackAction.seek);
    await _checkpoint();
  });

  @override
  Future<void> skipToNext() => _serial(() => _advance(automatic: false));
  @override
  Future<void> skipToPrevious() => _serial(() async {
    final previous = _reducer.previous(_queue);
    if (!identical(previous, _queue)) {
      await _change(previous, playNow: _desiredPlaying);
    } else if (_loaded) {
      await _seekSource(Duration.zero);
      _sendRoom(RoomPlaybackAction.seek);
      await _checkpoint();
    }
  });
  @override
  Future<void> skipToQueueItem(int index) => _serial(() async {
    final next = _reducer.jumpToIndex(_queue, index);
    if (!identical(next, _queue)) await _change(next, playNow: true);
  });

  Future<void> _advance({required bool automatic}) async {
    final next = _reducer.next(_queue, automatic: automatic);
    if (!identical(next, _queue)) {
      await _change(next, playNow: automatic || _desiredPlaying);
    } else if (automatic) {
      await _pause(manual: false);
    }
  }

  Future<void> _completeTrack() async {
    _sample();
    if (_sleepAtEnd || _fading) {
      cancelSleepTimer();
      await _pause(manual: true);
      await _applyVolume();
      return;
    }
    if (_room case final room?
        when !room.isHost && room.state.roomId.isNotEmpty) {
      await _pause(manual: false);
      return;
    }
    await _advance(automatic: true);
  }

  @override
  Future<void> stop() => _serial(() async {
    cancelSleepTimer();
    await _pause(manual: true);
    _resumePosition = position;
    _loaded = false;
    _setLease(null);
    await _player.stop();
    await _session?.setActive(false);
    await super.stop();
  });

  @override
  Future<void> setSpeed(double speed) => _serial(() async {
    if (!speed.isFinite) return;
    _speed = speed.clamp(0.5, 2.0).toDouble();
    for (final slot in _slots) {
      await slot.player.setSpeed(_speed);
    }
    _publish();
  });

  Future<void> setPitch(double pitch) => _serial(() async {
    if (!pitch.isFinite) return;
    _pitch = pitch.clamp(0.5, 2.0).toDouble();
    for (final slot in _slots) {
      await slot.player.setPitch(_pitch);
    }
    _publish();
  });

  Future<void> setSkipSilence(bool enabled) => _serial(() async {
    _skipSilence = enabled;
    for (final slot in _slots) {
      await slot.player.setSkipSilenceEnabled(enabled);
    }
  });

  Future<void> setCrossfadeSeconds(int seconds) => _serial(() async {
    _crossfadeSeconds = seconds.clamp(0, 12);
    if (_crossfadeSeconds == 0) {
      await _cancelCrossfade();
    }
  });

  Future<void> setEqualizer({
    required bool enabled,
    required List<double> bandGainsDb,
  }) => _serial(() async {
    _eqEnabled = enabled;
    _eqBandGainsDb = List<double>.unmodifiable(bandGainsDb);
    for (final slot in _slots) {
      await _applyEqualizerToSlot(slot);
    }
    if (!_disposed && _equalizerUpdates.hasListener) {
      _equalizerUpdates.add(await readEqualizerInfo());
    }
  });

  Future<EqualizerParametersInfo> readEqualizerInfo() async {
    final eq = _active.equalizer;
    if (eq != null) {
      try {
        final params = await eq.parameters.timeout(
          const Duration(milliseconds: 300),
        );
        return EqualizerParametersInfo(
          minDecibels: params.minDecibels,
          maxDecibels: params.maxDecibels,
          isHardwareAttached: true,
          bands: <EqualizerBandInfo>[
            for (var i = 0; i < params.bands.length; i++)
              EqualizerBandInfo(
                index: params.bands[i].index,
                lowerFrequency: params.bands[i].lowerFrequency,
                upperFrequency: params.bands[i].upperFrequency,
                centerFrequency: params.bands[i].centerFrequency,
                gainDb: i < _eqBandGainsDb.length
                    ? _eqBandGainsDb[i]
                          .clamp(params.minDecibels, params.maxDecibels)
                          .toDouble()
                    : 0.0,
              ),
          ],
        );
      } catch (_) {
        // ExoPlayer creates an audio session only after loading a source.
      }
    }
    return EqualizerParametersInfo.fallback(gainsDb: _eqBandGainsDb);
  }

  Future<void> _loadSourceOnSlot(
    _PlayerSlot slot,
    StreamLease lease, {
    Duration initialPosition = Duration.zero,
  }) async {
    await slot.player.setSpeed(_speed);
    await slot.player.setPitch(_pitch);
    await slot.player.setSkipSilenceEnabled(_skipSilence);
    await slot.player.setAudioSource(
      ja.AudioSource.uri(
        lease.url,
        headers: lease.headers.isEmpty ? null : lease.headers,
      ),
      initialPosition: initialPosition,
    );
    unawaited(_applyEqualizerToSlot(slot));
    if (identical(_active, slot) && !_disposed && _equalizerUpdates.hasListener) {
      unawaited(
        readEqualizerInfo().then<void>(
          (info) {
            if (!_disposed) _equalizerUpdates.add(info);
          },
          onError: (Object _, StackTrace _) {},
        ),
      );
    }
  }

  Future<void> _applyEqualizerToSlot(_PlayerSlot slot) async {
    final eq = slot.equalizer;
    if (eq == null) return;
    try {
      await eq.setEnabled(_eqEnabled);
      final params = await eq.parameters.timeout(
        const Duration(milliseconds: 250),
      );
      for (var i = 0; i < params.bands.length; i++) {
        final target = i < _eqBandGainsDb.length
            ? _eqBandGainsDb[i]
                  .clamp(params.minDecibels, params.maxDecibels)
                  .toDouble()
            : 0.0;
        await params.bands[i].setGain(target);
      }
    } catch (_) {
      // Android audio session not ready yet; _loadSourceOnSlot re-applies.
    }
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) => _edit(
    (s) => s.copyWith(
      repeatMode: switch (repeatMode) {
        AudioServiceRepeatMode.one => RepeatMode.one,
        AudioServiceRepeatMode.all ||
        AudioServiceRepeatMode.group => RepeatMode.all,
        _ => RepeatMode.off,
      },
      revision: s.revision + 1,
    ),
  );
  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) =>
      _queue.shuffleEnabled == (shuffleMode != AudioServiceShuffleMode.none)
      ? Future.value()
      : toggleShuffle();

  void _handleInterruption(AudioInterruptionEvent event) {
    _post(() async {
      if (event.type == AudioInterruptionType.duck) {
        _duck = event.begin ? 0.25 : 1;
        await _applyVolume();
      } else if (event.begin) {
        _resumeAfterFocus =
            event.type == AudioInterruptionType.pause && _desiredPlaying;
        await _pause(manual: false);
      } else if (_resumeAfterFocus &&
          event.type == AudioInterruptionType.pause) {
        _resumeAfterFocus = false;
        _desiredPlaying = true;
        await _resume();
        _sendRoom(RoomPlaybackAction.play);
      }
    });
  }

  Future<void> setLoudnessNormalization(bool enabled) => _serial(() async {
    _normalization = enabled;
    _gain = _normalize(_lease);
    await _applyVolume();
  });
  double _normalize(StreamLease? lease) =>
      !_normalization || lease?.loudnessDb == null
      ? 1
      : pow(10, (-lease!.loudnessDb!.clamp(0, 24)) / 20).toDouble();
  Future<void> _applyVolume() async {
    await _player.setVolume(
      (_duck * _gain * _fade * _crossfadeGain).clamp(0, 1).toDouble(),
    );
    if (_crossfadeOut case final outgoing?) {
      await outgoing.player.setVolume(
        (_duck * _crossfadeOutTrackGain * _fade * _crossfadeOutGain)
            .clamp(0, 1)
            .toDouble(),
      );
    }
  }

  static const Duration _defaultSleepFade = Duration(seconds: 30);

  Duration _sleepFadeLead(Duration duration) => duration > _defaultSleepFade
      ? _defaultSleepFade
      : Duration(milliseconds: max(400, duration.inMilliseconds ~/ 2));

  Duration _sleepEndOfTrackLead(Duration total) =>
      total > const Duration(seconds: 60)
      ? _defaultSleepFade
      : Duration(milliseconds: max(1000, total.inMilliseconds ~/ 3));

  void setSleepTimer(Duration duration) {
    cancelSleepTimer();
    _sleepDeadline = DateTime.now().add(duration);
    _sleepUpdates.add(sleepTimerState);
    _sleepTicker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _sleepUpdates.add(sleepTimerState),
    );
    final lead = _sleepFadeLead(duration);
    _sleepTimer = Timer(
      duration > lead ? duration - lead : Duration.zero,
      () => _fadeToSleep(fadeDuration: lead),
    );
  }

  void sleepAtEndOfTrack() {
    cancelSleepTimer();
    _sleepAtEnd = true;
    _sleepUpdates.add(sleepTimerState);
  }

  void cancelSleepTimer() {
    _sleepGeneration++;
    _sleepTimer?.cancel();
    _sleepTicker?.cancel();
    _sleepDeadline = null;
    _sleepAtEnd = _fading = false;
    if (!_disposed) _sleepUpdates.add(sleepTimerState);
    if (_fade != 1) {
      _fade = 1;
      _post(_applyVolume);
    }
  }

  void _fadeToSleep({Duration fadeDuration = _defaultSleepFade}) {
    if (_fading || _disposed) return;
    _fading = true;
    final generation = _sleepGeneration;
    _invalidateCrossfadePrep();
    const steps = 60;
    final stepDelay = Duration(
      milliseconds: max(10, fadeDuration.inMilliseconds ~/ steps),
    );
    unawaited(() async {
      for (var tick = steps - 1; tick >= 0; tick--) {
        if (generation != _sleepGeneration || _disposed) return;
        _fade = tick / steps;
        _post(_applyVolume);
        await Future<void>.delayed(stepDelay);
      }
      if (generation == _sleepGeneration && !_disposed) {
        _post(() async {
          if (generation != _sleepGeneration) return;
          await _pause(manual: true);
          cancelSleepTimer();
        });
      }
    }());
  }

  void _tick(Duration at) {
    _sample();
    if (!_loaded || !_player.playing) return;
    final total =
        _player.duration ??
        (_queue.currentEntry?.track.durationMs == null
            ? null
            : Duration(milliseconds: _queue.currentEntry!.track.durationMs!));
    if (total != null) {
      final remaining = total - at;
      if (_sleepAtEnd) {
        final lead = _sleepEndOfTrackLead(total);
        if (remaining <= lead) _fadeToSleep(fadeDuration: lead);
      }
      final lookaheadWindow = Duration(seconds: max(15, _crossfadeSeconds + 8));
      if (at.inMilliseconds * 2 >= total.inMilliseconds ||
          remaining <= lookaheadWindow) {
        _preResolve();
      }
      _maybeCrossfade(total: total, remaining: remaining);
    }
  }

  void _invalidateCrossfadePrep() {
    if (!_crossfading) {
      _crossfadeGeneration++;
      _crossfadeAttemptKey = null;
    }
  }

  QueueEntry? _nextAutoEntry() {
    if (_queue.repeatMode == RepeatMode.one) return null;
    final next = _reducer.next(_queue, automatic: true);
    if (identical(next, _queue)) return null;
    if (next.currentEntry?.entryId == _queue.currentEntry?.entryId) {
      return null;
    }
    return next.currentEntry;
  }

  void _maybeCrossfade({required Duration total, required Duration remaining}) {
    if (_crossfadeSeconds <= 0 ||
        _standby == null ||
        _crossfading ||
        _sleepAtEnd ||
        _fading ||
        _completionQueued ||
        !_desiredPlaying ||
        _queue.repeatMode == RepeatMode.one ||
        (_room != null && !_room!.isHost && _room!.state.roomId.isNotEmpty) ||
        total < const Duration(seconds: 4)) {
      return;
    }
    final maxAllowedMs = max(1000, total.inMilliseconds ~/ 2);
    final targetFadeMs = min(_crossfadeSeconds * 1000, maxAllowedMs);
    if (remaining > Duration(milliseconds: targetFadeMs) ||
        remaining <= const Duration(milliseconds: 250)) {
      return;
    }
    final current = _queue.currentEntry;
    final upcoming = _nextAutoEntry();
    if (current == null || upcoming == null) return;
    final key = '${current.entryId}->${upcoming.entryId}';
    if (_crossfadeAttemptKey == key) return;
    _crossfadeAttemptKey = key;
    final effectiveFade = Duration(
      milliseconds: min(targetFadeMs, remaining.inMilliseconds),
    );
    _scheduleCrossfade(
      sourceEntry: current,
      targetEntry: upcoming,
      fadeDuration: effectiveFade,
    );
  }

  void _scheduleCrossfade({
    required QueueEntry sourceEntry,
    required QueueEntry targetEntry,
    required Duration fadeDuration,
  }) {
    final generation = _crossfadeGeneration;
    final sourcePlayId = _playId;
    final quality = _quality();
    final ahead = _lookahead;

    Future<StreamLease?> resolveNext() async {
      if (ahead != null &&
          ahead.entryId == targetEntry.entryId &&
          ahead.quality == quality &&
          !_expired(ahead.lease, grace: const Duration(seconds: 30))) {
        return ahead.lease;
      }
      final result = await _resolver.resolve(
        targetEntry.track,
        quality: quality,
      );
      return result.fold((value) => value, (_) => null);
    }

    unawaited(
      resolveNext().then<void>((lease) {
        if (lease == null ||
            generation != _crossfadeGeneration ||
            _disposed ||
            _playId != sourcePlayId) {
          return;
        }
        _post(() async {
          if (generation != _crossfadeGeneration ||
              _disposed ||
              _playId != sourcePlayId ||
              !_loaded ||
              !_desiredPlaying ||
              !_player.playing ||
              _crossfading ||
              _sleepAtEnd ||
              _fading ||
              _completionQueued ||
              _queue.currentEntry?.entryId != sourceEntry.entryId ||
              _nextAutoEntry()?.entryId != targetEntry.entryId) {
            return;
          }
          final incoming = _standby;
          if (incoming == null) return;
          final outgoing = _active;
          final outgoingGain = _gain;

          try {
            await incoming.player.setVolume(0);
            await _loadSourceOnSlot(incoming, lease);
            if (generation != _crossfadeGeneration ||
                _disposed ||
                !_loaded ||
                !_desiredPlaying ||
                _queue.currentEntry?.entryId != sourceEntry.entryId) {
              try {
                await incoming.player.stop();
              } catch (_) {}
              return;
            }
            if (await _session?.setActive(true) == false) {
              try {
                await incoming.player.stop();
              } catch (_) {}
              return;
            }
            unawaited(
              incoming.player.play().then<void>(
                (_) {},
                onError: (Object _, StackTrace _) {},
              ),
            );
          } catch (_) {
            try {
              await incoming.player.stop();
            } catch (_) {}
            return;
          }

          _sample();
          final nextQueue = _reducer.next(_queue, automatic: true);
          _crossfadeOut = outgoing;
          _crossfadeOutTrackGain = outgoingGain;
          _crossfadeOutGain = 1.0;
          _crossfadeGain = 0.0;
          _active = incoming;
          _playId = const Uuid().v4();
          _startedAt = DateTime.now();
          _heard = 0;
          _counted = false;
          _wasAudible = false;
          _completionQueued = false;
          _recovered = false;
          _radioAttempt = null;
          _radioGeneration++;
          _resetStarvation(newPlay: true);
          _resumePosition = Duration.zero;
          _lookahead = null;
          _lookaheadAttempt = null;
          _setLease(lease);
          _gain = _normalize(lease);
          _assign(nextQueue);
          await _applyVolume();
          unawaited(_checkpoint());
          _sendRoom(RoomPlaybackAction.changeTrack);
          _topUp();

          final remainingNow = outgoing.player.duration == null
              ? fadeDuration
              : outgoing.player.duration! - outgoing.player.position;
          final ramp =
              remainingNow > const Duration(milliseconds: 250) &&
                  remainingNow < fadeDuration
              ? remainingNow
              : fadeDuration;
          final totalSteps = max(
            1,
            (ramp.inMilliseconds / _crossfadeStep.inMilliseconds).round(),
          );
          var step = 0;
          _crossfadeTimer = Timer.periodic(_crossfadeStep, (timer) {
            if (generation != _crossfadeGeneration || _disposed) {
              timer.cancel();
              return;
            }
            final currentStep = ++step;
            final t = (currentStep / totalSteps).clamp(0.0, 1.0);
            final angle = t * (pi / 2);
            final inGain = sin(angle);
            final outGain = cos(angle);
            _post(() async {
              if (generation != _crossfadeGeneration || _disposed) return;
              _crossfadeGain = inGain;
              _crossfadeOutGain = outGain;
              await _applyVolume();
              if (currentStep >= totalSteps) {
                await _finishCrossfade(generation);
              }
            });
            if (currentStep >= totalSteps) {
              timer.cancel();
            }
          });
        });
      }),
    );
  }

  Future<void> _finishCrossfade(int generation) async {
    if (generation != _crossfadeGeneration ||
        _disposed ||
        _crossfadeOut == null) {
      return;
    }
    _crossfadeAttemptKey = null;
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    final outgoing = _crossfadeOut;
    _crossfadeOut = null;
    _crossfadeGain = 1.0;
    _crossfadeOutGain = 1.0;
    _crossfadeOutTrackGain = 1.0;
    await _applyVolume();
    if (outgoing != null) {
      try {
        await outgoing.player.stop();
      } catch (_) {}
    }
  }

  Future<void> _cancelCrossfade() async {
    _crossfadeGeneration++;
    _crossfadeAttemptKey = null;
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    final outgoing = _crossfadeOut;
    _crossfadeOut = null;
    _crossfadeGain = 1.0;
    _crossfadeOutGain = 1.0;
    _crossfadeOutTrackGain = 1.0;
    if (outgoing != null) {
      try {
        await outgoing.player.stop();
      } catch (_) {}
    }
    if (!_disposed && _loaded) {
      await _applyVolume();
    }
  }

  void _preResolve() {
    if (_queue.repeatMode == RepeatMode.one) return;
    var index = _queue.currentIndex + 1;
    if (index >= _queue.entries.length && _queue.repeatMode == RepeatMode.all) {
      index = 0;
    }
    if (index >= _queue.entries.length) return;
    final next = _queue.entries[index];
    final quality = _quality();
    final key = (next.entryId, quality);
    if (_lookaheadAttempt == key) return;
    _lookaheadAttempt = key;
    unawaited(
      _resolver.resolve(next.track, quality: quality).then<void>((answer) {
        if (answer case Success<StreamLease>(:final value)
            when _lookaheadAttempt == key) {
          _lookahead = (entryId: next.entryId, quality: quality, lease: value);
        }
      }),
    );
  }

  void _topUp() {
    final current = _queue.currentEntry;
    if (current == null ||
        current.track.source != TrackSource.ytMusic ||
        !_queue.autoplayEnabled ||
        _queue.repeatMode != RepeatMode.off ||
        _queue.entries.length - _queue.currentIndex - 1 > 2 ||
        _radioAttempt == current.entryId ||
        (_room != null && !_room!.isHost && _room!.state.roomId.isNotEmpty)) {
      return;
    }
    _radioAttempt = current.entryId;
    final generation = _radioGeneration;
    unawaited(
      _catalog.radio(current.track.id).then<void>((answer) {
        _post(() async {
          if (generation != _radioGeneration ||
              _queue.currentEntry?.entryId != current.entryId ||
              _queue.entries.length - _queue.currentIndex - 1 > 2) {
            return;
          }
          if (_queue.repeatMode != RepeatMode.off) {
            _radioAttempt = null;
            return;
          }
          if (answer case Success(:final value)) {
            final tracks = value.shelves
                .expand((s) => s.items)
                .map((i) => i.track)
                .whereType<Track>();
            final next = _reducer.appendAutoplayTracks(_queue, tracks);
            if (!identical(next, _queue)) {
              _assign(next);
              _sendRoom(RoomPlaybackAction.syncQueue);
              await _checkpoint();
            }
          }
        });
      }),
    );
  }

  void _sample() {
    final now = _clock.elapsedMilliseconds;
    final elapsed = now - _lastSampleAt;
    _lastSampleAt = now;
    final audible =
        _loaded &&
        _desiredPlaying &&
        _player.playing &&
        _player.processingState == ja.ProcessingState.ready;
    if (_wasAudible && elapsed > 0 && elapsed <= 1500) _heard += elapsed;
    _wasAudible = audible;
    final entry = _queue.currentEntry;
    final id = _playId;
    if (!_counted &&
        _recordListening() &&
        entry != null &&
        id != null &&
        _startedAt != null) {
      final total = _player.duration?.inMilliseconds ?? entry.track.durationMs;
      if (_heard >= 25000 ||
          (total != null && total > 0 && _heard * 2 >= total)) {
        _counted = true;
        final listen = ListenEvent(
          id: id,
          track: entry.track,
          startedAt: _startedAt!,
          heardMs: _heard,
        );
        _post(() => _db.saveListenEvent(listen));
      }
    }
  }

  Future<void> _checkpoint() async {
    if (_persistedRevision == _queue.revision) {
      await _db.saveQueuePosition(position.inMilliseconds);
    } else {
      final state = _queue;
      await _db.saveQueueSnapshot(state, positionMs: position.inMilliseconds);
      _persistedRevision = state.revision;
    }
  }

  void bindRoom(MeAndUService room) {
    if (identical(_room, room)) return;
    unawaited(_roomSub?.cancel());
    for (final listener in _roomListeners) {
      unawaited(listener.cancel());
    }
    _roomListeners.clear();
    _room = room;
    String? hosting;
    _roomListeners.add(
      room.states.listen((snapshot) {
        final roomId = room.isHost && snapshot.roomId.isNotEmpty
            ? snapshot.roomId
            : null;
        if (roomId != null && hosting != roomId) {
          _post(() async {
            if (identical(room, _room) &&
                room.isHost &&
                room.state.roomId == roomId) {
              _sendRoom(RoomPlaybackAction.changeTrack);
            }
          });
        }
        hosting = roomId;
      }),
    );
    _roomListeners.add(
      room.approvedSuggestions.listen((track) {
        if (identical(room, _room) && room.isHost) {
          unawaited(addTracks([track]));
        }
      }),
    );
    _roomSub = room.commands.listen((command) {
      _post(() async {
        if (!identical(room, _room) ||
            room.state.roomId != command.state.roomId) {
          return;
        }
        final relayedGuestAction = room.isHost;
        if (relayedGuestAction) {
          switch (command.action) {
            case RoomPlaybackAction.play:
              _desiredPlaying = true;
              if (_loaded) {
                await _resume();
              } else if (_queue.currentEntry case final current?) {
                await _load(current, position);
              }
            case RoomPlaybackAction.pause:
              await _pause(manual: true);
            case RoomPlaybackAction.seek:
              _resumePosition = Duration(
                milliseconds: max(0, command.state.positionMs),
              );
              if (_loaded) await _seekSource(_resumePosition);
              await _checkpoint();
            default:
              return;
          }
          if (command.action != RoomPlaybackAction.pause) {
            _sendRoom(command.action);
          }
          return;
        }
        await room.applyRemote(() async {
          final remote = command.state;
          final current = remote.currentEntryId;
          if (current == null) {
            if (_desiredPlaying) await _pause(manual: true);
            return;
          }
          final next = QueueState(
            entries: remote.entries,
            currentIndex: 0,
            revision: _queue.revision + 1,
            autoplayEnabled: _queue.autoplayEnabled,
          );
          if (current != _queue.currentEntry?.entryId) {
            await _change(
              next,
              playNow: remote.playing,
              at: room.targetPosition(snapshot: remote),
            );
          } else if (command.action == RoomPlaybackAction.syncQueue) {
            _assign(next);
          }
          final correction = room.driftCorrection(
            position,
            snapshot: remote,
            buffering: _player.processingState == ja.ProcessingState.buffering,
          );
          if (correction != null) {
            _resumePosition = correction;
            if (_loaded) await _seekSource(correction);
          }
          if (remote.playing && !_desiredPlaying) {
            _desiredPlaying = true;
            if (_loaded) {
              await _resume();
            } else {
              await _load(_queue.currentEntry!, _resumePosition);
            }
          } else if (!remote.playing && _desiredPlaying) {
            await _pause(manual: true);
          }
        });
      });
    });
  }

  void _sendRoom(RoomPlaybackAction action) {
    _room?.publish(
      action,
      position: position,
      playing: _desiredPlaying,
      current: _queue.currentEntry?.track,
      shuffle: _queue.shuffleEnabled,
      repeat: _queue.repeatMode,
      queue:
          action == RoomPlaybackAction.changeTrack ||
              action == RoomPlaybackAction.syncQueue
          ? _queue.entries.skip(_queue.currentIndex + 1).map((e) => e.track)
          : null,
    );
  }

  Future<void> dispose() async {
    cancelSleepTimer();
    _crossfadeGeneration++;
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    _crossfadeOut = null;
    _checkpointTimer?.cancel();
    await _roomSub?.cancel();
    for (final listener in _roomListeners) {
      await listener.cancel();
    }
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _serial(_checkpoint);
    _disposed = true;
    for (final slot in _slots) {
      await slot.player.dispose();
    }
    await Future.wait([
      _queueUpdates.close(),
      _positions.close(),
      _leases.close(),
      _sleepUpdates.close(),
      _equalizerUpdates.close(),
      _errors.close(),
    ]);
  }
}
