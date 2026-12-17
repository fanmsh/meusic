import 'queue_models.dart';
import 'track.dart';

enum RoomSyncStatus {
  idle,
  connecting,
  waitingForApproval,
  synced,
  buffering,
  reconnecting,
  unavailable,
}

class RoomParticipant {
  const RoomParticipant({
    required this.id,
    required this.displayName,
    this.canControl = false,
    this.syncStatus = RoomSyncStatus.idle,
  });
  final String id, displayName;
  final bool canControl;
  final RoomSyncStatus syncStatus;
}

class RoomSuggestion {
  const RoomSuggestion({
    required this.id,
    required this.participantId,
    required this.track,
    required this.createdAt,
  });
  final String id, participantId;
  final Track track;
  final DateTime createdAt;
}

class MeAndURoomState {
  MeAndURoomState({
    required this.roomId,
    required this.hostId,
    this.revision = 0,
    this.currentEntryId,
    this.positionMs = 0,
    this.serverEpochMs,
    this.playing = false,
    this.rate = 1,
    this.syncStatus = RoomSyncStatus.idle,
    Iterable<RoomParticipant> participants = const [],
    Iterable<RoomSuggestion> suggestions = const [],
    Iterable<QueueEntry> entries = const [],
  }) : participants = List.unmodifiable(participants),
       suggestions = List.unmodifiable(suggestions),
       entries = List.unmodifiable(entries);
  final String roomId, hostId;
  final String? currentEntryId;
  final int revision, positionMs;
  final int? serverEpochMs;
  final bool playing;
  final double rate;
  final RoomSyncStatus syncStatus;
  final List<RoomParticipant> participants;
  final List<RoomSuggestion> suggestions;
  final List<QueueEntry> entries;
}
