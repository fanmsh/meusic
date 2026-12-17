import 'package:uuid/uuid.dart';

import 'track.dart';

enum QueueLane { history, user, context, autoplay }

enum RepeatMode { off, all, one }

class QueueEntry {
  QueueEntry({String? entryId, required this.track, required this.lane})
    : entryId = entryId ?? const Uuid().v4();
  final String entryId;
  final Track track;
  final QueueLane lane;

  QueueEntry copyWith({Track? track, QueueLane? lane}) => QueueEntry(
    entryId: entryId,
    track: track ?? this.track,
    lane: lane ?? this.lane,
  );
}

class QueueState {
  QueueState({
    Iterable<QueueEntry> entries = const [],
    this.currentIndex = -1,
    this.repeatMode = RepeatMode.off,
    this.shuffleEnabled = false,
    this.autoplayEnabled = true,
    Iterable<String> originalOrderIds = const [],
    this.revision = 0,
  }) : entries = List.unmodifiable(entries),
       originalOrderIds = List.unmodifiable(originalOrderIds) {
    if (currentIndex < -1 || currentIndex >= this.entries.length) {
      throw RangeError.value(currentIndex, 'currentIndex');
    }
  }

  final List<QueueEntry> entries;
  final List<String> originalOrderIds;
  final int currentIndex, revision;
  final RepeatMode repeatMode;
  final bool shuffleEnabled, autoplayEnabled;

  QueueEntry? get currentEntry =>
      currentIndex < 0 ? null : entries[currentIndex];

  QueueState copyWith({
    Iterable<QueueEntry>? entries,
    int? currentIndex,
    RepeatMode? repeatMode,
    bool? shuffleEnabled,
    bool? autoplayEnabled,
    Iterable<String>? originalOrderIds,
    int? revision,
  }) => QueueState(
    entries: entries ?? this.entries,
    currentIndex: currentIndex ?? this.currentIndex,
    repeatMode: repeatMode ?? this.repeatMode,
    shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
    autoplayEnabled: autoplayEnabled ?? this.autoplayEnabled,
    originalOrderIds: originalOrderIds ?? this.originalOrderIds,
    revision: revision ?? this.revision,
  );
}
