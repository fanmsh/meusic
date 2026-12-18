import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../innertube/json_read.dart';
import '../models/queue_models.dart';
import '../models/room_models.dart';
import '../models/track.dart';

enum RoomPlaybackAction { play, pause, seek, changeTrack, syncQueue }

typedef RoomCommand = ({RoomPlaybackAction action, MeAndURoomState state});

class MeAndUService {
  MeAndUService({
    this.relayUrl,
    WebSocketChannel Function(Uri)? connect,
    DateTime Function()? now,
  }) : _connect = connect ?? WebSocketChannel.connect,
       _now = now ?? DateTime.now;
  final Uri? relayUrl;
  bool get hasRelayUrl {
    final url = relayUrl;
    return url != null &&
        const {'ws', 'wss'}.contains(url.scheme) &&
        url.host.isNotEmpty;
  }
  final WebSocketChannel Function(Uri) _connect;
  final DateTime Function() _now;
  final _updates = StreamController<MeAndURoomState>.broadcast();
  final _commands = StreamController<RoomCommand>.broadcast();
  final _joinRequests = StreamController<RoomParticipant>.broadcast();
  final _pendingJoins = <String, RoomParticipant>{};
  final _joinUpdates = StreamController<List<RoomParticipant>>.broadcast();
  final _approved = StreamController<Track>.broadcast();
  WebSocketChannel? _socket;
  StreamSubscription<Object?>? _subscription;
  Timer? _keepalive, _reconnect;
  String? _token, _userId;
  int _epoch = 0, _retries = 0, _applying = 0;
  bool _disposed = false;
  bool _guestControl = false;
  MeAndURoomState _state = MeAndURoomState(roomId: '', hostId: '');
  MeAndURoomState get state => _state;
  bool get isHost => _userId != null && _userId == _state.hostId;
  bool get applyingRemote => _applying > 0;
  Stream<MeAndURoomState> get states => Stream.multi((listener) {
    final subscription = _updates.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = subscription.cancel;
    listener.add(_state);
  }, isBroadcast: true);

  Stream<RoomCommand> get commands => _commands.stream;
  Stream<RoomParticipant> get joinRequests => _joinRequests.stream;
  Stream<List<RoomParticipant>> get pendingJoins => Stream.multi((listener) {
    final subscription = _joinUpdates.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = subscription.cancel;
    listener.add(List.unmodifiable(_pendingJoins.values));
  }, isBroadcast: true);

  void _emitPendingJoins() {
    if (!_joinUpdates.isClosed) {
      _joinUpdates.add(List.unmodifiable(_pendingJoins.values));
    }
  }

  Stream<Track> get approvedSuggestions => _approved.stream;

  Future<void> create(String username) => _start({
    'type': 'create_room',
    'username': username,
  }, RoomSyncStatus.connecting);
  Future<void> join(String code, String username) => _start({
    'type': 'join_room',
    'room_code': code.trim().toUpperCase(),
    'username': username,
  }, RoomSyncStatus.waitingForApproval);

  Future<void> _start(JsonMap message, RoomSyncStatus status) async {
    await leave();
    _update(status: status);
    await _open(message);
  }

  Future<void> _open(JsonMap message) async {
    if (_disposed) return;
    final epoch = ++_epoch;
    try {
      final url = relayUrl;
      if (url == null ||
          !const {'ws', 'wss'}.contains(url.scheme) ||
          url.host.isEmpty) {
        throw const FormatException(
          'Configure a Me & U relay WebSocket URL in Settings first.',
        );
      }
      final socket = _connect(url);
      _socket = socket;
      _subscription = socket.stream.listen(
        (event) {
          if (epoch == _epoch) _receive(event);
        },
        onError: (Object _) => _lost(epoch),
        onDone: () => _lost(epoch),
      );
      await socket.ready.timeout(const Duration(seconds: 10));
      if (epoch != _epoch) return;
      _send(message);
      _keepalive = Timer.periodic(const Duration(seconds: 20), (_) {
        _send({'type': 'ping'});
        if (!isHost && _token != null) _send({'type': 'request_sync'});
      });
    } on Exception {
      _lost(epoch);
    }
  }

  void _lost(int epoch) {
    if (epoch != _epoch || _disposed) return;
    _epoch++;
    _keepalive?.cancel();
    unawaited(_subscription?.cancel());
    unawaited(_socket?.sink.close());
    _socket = null;
    final token = _token;
    if (token == null || _retries >= 5) {
      _update(status: RoomSyncStatus.unavailable);
      return;
    }
    _update(status: RoomSyncStatus.reconnecting);
    _reconnect = Timer(
      Duration(seconds: 1 << _retries++),
      () => unawaited(_open({'type': 'reconnect', 'session_token': token})),
    );
  }

  void _send(JsonMap payload) => _socket?.sink.add(jsonEncode(payload));

  void decideJoin(String id, {required bool approve}) {
    if (isHost) {
      _send({'type': approve ? 'approve_join' : 'reject_join', 'user_id': id});
      if (_pendingJoins.remove(id) != null) _emitPendingJoins();
    }
  }

  void setGuestControl(bool on) {
    if (isHost) _send({'type': 'set_guest_control', 'on': on});
  }

  void suggest(Track track) {
    final descriptor = _encodeTrack(track);
    if (!isHost && _token != null && descriptor != null) {
      _send({'type': 'suggest', 'track': descriptor});
    }
  }

  void decideSuggestion(String id, {required bool approve}) {
    if (isHost) {
      _send({
        'type': approve ? 'approve_suggestion' : 'reject_suggestion',
        'id': id,
      });
    }
  }

  void publish(
    RoomPlaybackAction action, {
    Duration position = Duration.zero,
    bool playing = false,
    Track? current,
    Iterable<Track>? queue,
    bool? shuffle,
    RepeatMode? repeat,
  }) {
    if (applyingRemote || _token == null) return;
    final descriptor = current == null ? null : _encodeTrack(current);
    if (current != null && descriptor == null) return;
    final kind = switch (action) {
      RoomPlaybackAction.changeTrack => 'change_track',
      RoomPlaybackAction.syncQueue => 'sync_queue',
      _ => action.name,
    };
    if (!isHost) {
      if (_guestControl &&
          action != RoomPlaybackAction.changeTrack &&
          action != RoomPlaybackAction.syncQueue) {
        _send({
          'type': 'remote',
          'action': {'kind': kind, 'position_ms': position.inMilliseconds},
        });
      }
      return;
    }
    _send({
      'type': 'playback',
      'kind': kind,
      'position_ms': position.inMilliseconds,
      'playing': playing,
      'track': ?descriptor,
      'shuffle': ?shuffle,
      'repeat': ?repeat?.name,
      if (queue != null)
        'queue': queue.map(_encodeTrack).whereType<JsonMap>().take(50).toList(),
    });
  }

  Future<T> applyRemote<T>(Future<T> Function() apply) async {
    _applying++;
    try {
      return await apply();
    } finally {
      _applying--;
    }
  }

  Duration targetPosition({MeAndURoomState? snapshot}) {
    final s = snapshot ?? _state;
    final elapsed = s.serverEpochMs == null || !s.playing
        ? 0
        : _now().millisecondsSinceEpoch - s.serverEpochMs!;
    final value = s.positionMs + (max(0, elapsed) * s.rate).round();
    final maxPosition =
        s.entries.firstOrNull?.track.durationMs ?? max(0, value);
    return Duration(milliseconds: value.clamp(0, max(0, maxPosition)));
  }

  Duration? driftCorrection(
    Duration actual, {
    bool buffering = false,
    MeAndURoomState? snapshot,
  }) {
    if (buffering) return null;
    final target = targetPosition(snapshot: snapshot);
    return (target - actual).inMilliseconds.abs() > 750 ? target : null;
  }

  void _receive(Object? event) {
    if (event is! String || event.length > 256 * 1024) return;
    JsonMap packet;
    try {
      packet = object(jsonDecode(event));
    } on FormatException {
      return;
    }
    switch (packet['type']) {
      case 'room_created' || 'join_approved' || 'reconnected':
        _token = string(packet['session_token']) ?? _token;
        _userId = string(packet['user_id']);
        _retries = 0;
        _snapshot(object(packet['state']));
      case 'sync_state':
        _snapshot(object(packet['state']));
      case 'sync_playback':
        if (!isHost) _playback(packet);
      case 'join_request':
        if (string(packet['user_id']) case final String id when isHost) {
          final request = RoomParticipant(
            id: id,
            displayName: string(packet['username']) ?? id,
            syncStatus: RoomSyncStatus.waitingForApproval,
          );
          _pendingJoins[id] = request;
          _emitPendingJoins();
          _joinRequests.add(request);
        }
      case 'user_joined':
        final user = _participant(object(packet['user']), _state.hostId);
        if (user != null) {
          _update(
            participants: [
              ..._state.participants.where((p) => p.id != user.id),
              user,
            ],
          );
        }
      case 'user_left':
        _update(
          participants: _state.participants.where(
            (p) => p.id != packet['user_id'],
          ),
        );
      case 'user_disconnected' || 'user_reconnected':
        _update(
          participants: _state.participants.map(
            (p) => p.id == packet['user_id']
                ? RoomParticipant(
                    id: p.id,
                    displayName: p.displayName,
                    canControl: p.canControl,
                    syncStatus: packet['type'] == 'user_reconnected'
                        ? RoomSyncStatus.synced
                        : RoomSyncStatus.reconnecting,
                  )
                : p,
          ),
        );
      case 'host_changed':
        _guestControl = false;
        final host = string(packet['host_id']);
        _update(
          hostId: host,
          participants: _state.participants.map(
            (p) => RoomParticipant(
              id: p.id,
              displayName: p.displayName,
              canControl: p.id == host,
              syncStatus: p.syncStatus,
            ),
          ),
        );
      case 'guest_control':
        _guestControl = packet['on'] == true;
        _update(
          participants: _state.participants.map(
            (p) => RoomParticipant(
              id: p.id,
              displayName: p.displayName,
              canControl: p.id == _state.hostId || _guestControl,
              syncStatus: p.syncStatus,
            ),
          ),
        );
      case 'suggestion_received':
        final row = object(packet['suggestion']);
        final track = _decodeTrack(row['track']);
        final id = string(row['id']);
        if (track != null && id != null) {
          _update(
            suggestions: [
              ..._state.suggestions.where((s) => s.id != id),
              RoomSuggestion(
                id: id,
                participantId: string(row['from_user_id']) ?? '',
                track: track,
                createdAt: _now(),
              ),
            ],
          );
        }
      case 'suggestion_approved' || 'suggestion_rejected':
        if (isHost && packet['type'] == 'suggestion_approved') {
          final accepted = _state.suggestions
              .where((s) => s.id == packet['id'])
              .firstOrNull;
          if (accepted != null) _approved.add(accepted.track);
        }
        _update(
          suggestions: _state.suggestions.where((s) => s.id != packet['id']),
        );
      case 'kicked' || 'join_rejected':
        unawaited(
          leave().then((_) => _update(status: RoomSyncStatus.unavailable)),
        );
      case 'error':
        if (_state.syncStatus != RoomSyncStatus.synced) {
          _update(status: RoomSyncStatus.unavailable);
        }
      case 'remote':
        if (!isHost) return;
        final command = object(packet['action']);
        final action = _action(command['kind']);
        if (action != RoomPlaybackAction.play &&
            action != RoomPlaybackAction.pause &&
            action != RoomPlaybackAction.seek) {
          return;
        }
        final remote = MeAndURoomState(
          roomId: state.roomId,
          hostId: state.hostId,
          entries: state.entries,
          currentEntryId: state.currentEntryId,
          positionMs: number(command['position_ms'])?.toInt() ?? 0,
        );
        _commands.add((action: action!, state: remote));
    }
  }

  RoomPlaybackAction? _action(Object? kind) => switch (kind) {
    'play' => RoomPlaybackAction.play,
    'pause' => RoomPlaybackAction.pause,
    'seek' => RoomPlaybackAction.seek,
    'change_track' => RoomPlaybackAction.changeTrack,
    'sync_queue' => RoomPlaybackAction.syncQueue,
    _ => null,
  };

  void _snapshot(JsonMap data) {
    final room = string(data['room_code']);
    final host = string(data['host_id']);
    if (room == null || host == null) return;
    _guestControl = data['guest_control'] == true;
    final track = _decodeTrack(data['current_track']);
    final entries = _entries(track, data['queue'], keepCurrent: true);
    final changed =
        state.currentEntryId !=
        (track == null ? null : entries.firstOrNull?.entryId);
    _update(
      roomId: room,
      hostId: host,
      entries: entries,
      clearCurrent: track == null,
      playing: data['is_playing'] == true,
      position: number(data['position_ms'])?.toInt() ?? 0,
      serverEpoch: number(data['last_update_ms'])?.toInt(),
      status: RoomSyncStatus.synced,
      participants: array(data['users'])
          .map((u) => _participant(object(u), host))
          .whereType<RoomParticipant>(),
    );
    if (!isHost && !_commands.isClosed) {
      _commands.add((
        action: changed
            ? RoomPlaybackAction.changeTrack
            : RoomPlaybackAction.syncQueue,
        state: _state,
      ));
    }
  }

  void _playback(JsonMap packet) {
    final action = _action(packet['kind']);
    if (action == null) return;
    final changesTrack = action == RoomPlaybackAction.changeTrack;
    final previous = _state.currentEntryId == null
        ? null
        : _state.entries.firstOrNull?.track;
    final track = changesTrack ? _decodeTrack(packet['track']) : previous;
    final entries = packet['queue'] is List || changesTrack
        ? _entries(track, packet['queue'], keepCurrent: !changesTrack)
        : null;
    final isPlaying = switch (action) {
      RoomPlaybackAction.play => true,
      RoomPlaybackAction.pause => false,
      RoomPlaybackAction.changeTrack => packet['playing'] == true,
      _ => null,
    };
    _update(
      entries: entries,
      clearCurrent: track == null,
      playing: isPlaying,
      position: action == RoomPlaybackAction.syncQueue
          ? null
          : number(packet['position_ms'])?.toInt(),
      serverEpoch: action == RoomPlaybackAction.syncQueue
          ? null
          : number(packet['server_time_ms'])?.toInt(),
    );
    _commands.add((action: action, state: _state));
  }

  List<QueueEntry> _entries(
    Track? current,
    Object? queue, {
    required bool keepCurrent,
  }) {
    final previous = state.currentEntryId == null
        ? null
        : state.entries.firstOrNull;
    final upcoming = state.entries.skip(previous == null ? 0 : 1).toList();
    final tracks = queue == null
        ? upcoming.map((e) => e.track)
        : array(queue).take(50).map(_decodeTrack).whereType<Track>();
    return [
      if (current != null)
        if (keepCurrent && current.id == previous?.track.id)
          previous!.copyWith(track: current)
        else
          QueueEntry(track: current, lane: QueueLane.context),
      for (final (i, track) in tracks.indexed)
        if (i < upcoming.length && upcoming[i].track.id == track.id)
          upcoming[i].copyWith(track: track)
        else
          QueueEntry(track: track, lane: QueueLane.context),
    ];
  }

  RoomParticipant? _participant(JsonMap row, String host) {
    final id = string(row['user_id']);
    if (id == null) return null;
    return RoomParticipant(
      id: id,
      displayName: string(row['username']) ?? id,
      canControl: id == host || _guestControl,
      syncStatus: row['is_connected'] == false
          ? RoomSyncStatus.reconnecting
          : RoomSyncStatus.synced,
    );
  }

  void _update({
    String? roomId,
    String? hostId,
    int? position,
    int? serverEpoch,
    bool? playing,
    RoomSyncStatus? status,
    Iterable<RoomParticipant>? participants,
    Iterable<RoomSuggestion>? suggestions,
    List<QueueEntry>? entries,
    bool clearCurrent = false,
  }) {
    final old = _state;
    _state = MeAndURoomState(
      roomId: roomId ?? old.roomId,
      hostId: hostId ?? old.hostId,
      revision: old.revision + 1,
      positionMs: position ?? old.positionMs,
      serverEpochMs: serverEpoch != null && serverEpoch > 0
          ? serverEpoch
          : position != null
          ? _now().millisecondsSinceEpoch
          : old.serverEpochMs,
      playing: playing ?? old.playing,
      syncStatus: status ?? old.syncStatus,
      participants: participants ?? old.participants,
      suggestions: suggestions ?? old.suggestions,
      currentEntryId: clearCurrent
          ? null
          : entries == null
          ? old.currentEntryId
          : entries.firstOrNull?.entryId,
      entries: entries ?? old.entries,
    );
    if (!_updates.isClosed) _updates.add(_state);
  }

  static final _catalogId = RegExp(r'^[A-Za-z0-9_-]{11}$');
  static String? _safeArtwork(String? value) {
    final uri = Uri.tryParse(value ?? '');
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        !const {
          'i.ytimg.com',
          'lh3.googleusercontent.com',
          'yt3.googleusercontent.com',
        }.contains(uri.host)) {
      return null;
    }
    return uri.removeFragment().replace(query: '').toString();
  }

  static String _label(String value) => value
      .replaceAll(
        RegExp(r'\b(?:https?|file|content)://\S+', caseSensitive: false),
        '',
      )
      .trim();

  static JsonMap? _encodeTrack(Track track) =>
      track.source != TrackSource.ytMusic ||
          track.localUri != null ||
          !_catalogId.hasMatch(track.id)
      ? null
      : {
          'id': track.id,
          'title': _label(track.title),
          'artist': _label(track.artists.map((a) => a.name).join(', ')),
          'thumbnail': ?_safeArtwork(track.artworkUrl),
          'duration_ms': track.durationMs ?? 0,
        };
  static Track? _decodeTrack(Object? data) {
    final row = object(data);
    final id = string(row['id']), title = string(row['title']);
    if (id == null || title == null || !_catalogId.hasMatch(id)) return null;
    final artist = string(row['artist']);
    final duration = number(row['duration_ms'])?.toInt();
    return Track(
      id: id,
      source: TrackSource.ytMusic,
      title: _label(title),
      artists: [if (artist != null) ArtistRef(name: _label(artist))],
      durationMs: duration != null && duration > 0 ? duration : null,
      artworkUrl: _safeArtwork(string(row['thumbnail'])),
    );
  }

  Future<void> leave() async {
    _epoch++;
    _keepalive?.cancel();
    _reconnect?.cancel();
    if (_token != null) _send({'type': 'leave_room'});
    _token = _userId = null;
    _pendingJoins.clear();
    _emitPendingJoins();
    _retries = 0;
    _guestControl = false;
    final subscription = _subscription;
    final socket = _socket;
    _subscription = null;
    _socket = null;
    await subscription?.cancel();
    await socket?.sink.close();
    _state = MeAndURoomState(roomId: '', hostId: '');
    if (!_updates.isClosed) _updates.add(_state);
  }

  Future<void> dispose() async {
    _disposed = true;
    await leave();
    await _updates.close();
    await _joinRequests.close();
    await _joinUpdates.close();
    await _approved.close();
    await _commands.close();
  }
}
