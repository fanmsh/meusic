import 'dart:math';

import '../data/models/queue_models.dart';
import '../data/models/track.dart';

class QueueReducer {
  const QueueReducer({this.newId});
  final String Function()? newId;

  QueueEntry _entry(Track track, QueueLane lane) =>
      QueueEntry(track: track, lane: lane, entryId: newId?.call());

  QueueState _write(
    QueueState s,
    List<QueueEntry> entries,
    int index, {
    Iterable<String>? order,
  }) {
    final ids = entries.map((e) => e.entryId).toSet();
    final original = (order ?? s.originalOrderIds).where(ids.contains).toSet();
    if (s.shuffleEnabled) original.addAll(ids);
    return s.copyWith(
      entries: [
        for (final (i, e) in entries.indexed)
          if (i < index)
            e.copyWith(lane: QueueLane.history)
          else if (e.lane == QueueLane.history)
            e.copyWith(lane: QueueLane.context)
          else
            e,
      ],
      currentIndex: index,
      revision: s.revision + 1,
      originalOrderIds: original,
    );
  }

  QueueState setQueueAndPlay(
    QueueState s,
    Iterable<Track> tracks, {
    int index = 0,
    int seed = 0,
  }) {
    final entries = tracks.map((t) => _entry(t, QueueLane.context)).toList();
    if (entries.isEmpty) return _write(s, [], -1, order: []);
    RangeError.checkValidIndex(index, entries);
    final next = _write(
      s.copyWith(shuffleEnabled: false),
      entries,
      index,
      order: [],
    );
    return s.shuffleEnabled ? toggleShuffle(next, seed: seed) : next;
  }

  QueueState _insert(
    QueueState s,
    Iterable<Track> tracks,
    QueueLane lane, {
    bool first = false,
  }) {
    final added = tracks.map((t) => _entry(t, lane)).toList();
    if (added.isEmpty) return s;
    final entries = s.entries.toList();
    var at = s.currentIndex + 1;
    if (!first) {
      while (at < entries.length && entries[at].lane.index <= lane.index) {
        at++;
      }
    }
    entries.insertAll(at, added);
    return _write(s, entries, s.currentIndex);
  }

  QueueState playNext(QueueState s, Iterable<Track> tracks) =>
      _insert(s, tracks, QueueLane.user, first: true);
  QueueState addToQueue(QueueState s, Iterable<Track> tracks) =>
      _insert(s, tracks, QueueLane.user);

  QueueState appendAutoplayTracks(QueueState s, Iterable<Track> tracks) {
    if (!s.autoplayEnabled) return s;
    final seen = s.entries.map((e) => e.track.id).toSet();
    return _insert(s, tracks.where((t) => seen.add(t.id)), QueueLane.autoplay);
  }

  QueueState removeAt(QueueState s, int index) {
    if (index < 0 || index >= s.entries.length) return s;
    final list = s.entries.toList()..removeAt(index);
    final current = index < s.currentIndex
        ? s.currentIndex - 1
        : min(s.currentIndex, list.length - 1);
    return _write(s, list, current);
  }

  QueueState restoreUpcomingEntry(QueueState s, QueueEntry entry, int index) {
    if (s.entries.any((candidate) => candidate.entryId == entry.entryId)) {
      return s;
    }
    final entries = s.entries.toList();
    var low = s.currentIndex + 1;
    while (low < entries.length && entries[low].lane.index < entry.lane.index) {
      low++;
    }
    var high = low;
    while (high < entries.length && entries[high].lane == entry.lane) {
      high++;
    }
    final target = index.clamp(low, high);
    entries.insert(target, entry);
    final order = s.originalOrderIds.toList();
    if (s.shuffleEnabled) {
      final anchor = target + 1 < entries.length
          ? order.indexOf(entries[target + 1].entryId)
          : -1;
      order.insert(anchor < 0 ? order.length : anchor, entry.entryId);
    }
    return _write(s, entries, s.currentIndex, order: order);
  }

  /// Indices are final row indices. Across-lane moves promote to the manual
  /// lane, clamping the destination to preserve upcoming lane precedence.
  QueueState reorder(QueueState s, int from, int to) {
    if (from <= s.currentIndex ||
        to <= s.currentIndex ||
        from >= s.entries.length ||
        to >= s.entries.length ||
        from == to) {
      return s;
    }
    final entries = s.entries.toList();
    final destination = entries[to].lane;
    var item = entries.removeAt(from);
    if (item.lane != destination) {
      item = item.copyWith(lane: QueueLane.user);
      final nextLane = entries.indexWhere(
        (e) => e.lane != QueueLane.user,
        s.currentIndex + 1,
      );
      to = min(to, nextLane < 0 ? entries.length : nextLane);
    }
    entries.insert(to, item);
    final order = s.originalOrderIds.toList();
    if (s.shuffleEnabled) {
      order.remove(item.entryId);
      final anchor = to + 1 < entries.length
          ? order.indexOf(entries[to + 1].entryId)
          : -1;
      order.insert(anchor < 0 ? order.length : anchor, item.entryId);
    }
    return _write(s, entries, s.currentIndex, order: order);
  }

  QueueState jumpToIndex(QueueState s, int index) {
    if (index < 0 || index >= s.entries.length || index == s.currentIndex) {
      return s;
    }
    final entries = s.entries.toList();
    if (index < s.currentIndex) {
      final tail = entries.sublist(index + 1);
      return _write(s, [
        ...entries.take(index + 1),
        for (final lane in [
          QueueLane.user,
          QueueLane.context,
          QueueLane.autoplay,
        ])
          ...tail.where(
            (e) =>
                e.lane == lane ||
                (lane == QueueLane.context && e.lane == QueueLane.history),
          ),
      ], index);
    }
    return _write(s, entries, index);
  }

  QueueState next(QueueState s, {bool automatic = true}) {
    if (automatic && s.repeatMode == RepeatMode.one && s.currentEntry != null) {
      return s.copyWith(revision: s.revision + 1);
    }
    if (s.currentIndex + 1 < s.entries.length) {
      return jumpToIndex(s, s.currentIndex + 1);
    }
    if (s.repeatMode == RepeatMode.all && s.entries.isNotEmpty) {
      if (s.entries.length == 1) return s.copyWith(revision: s.revision + 1);
      return jumpToIndex(s, 0);
    }
    return s;
  }

  QueueState previous(QueueState s) => s.currentIndex > 0
      ? jumpToIndex(s, s.currentIndex - 1)
      : s.repeatMode == RepeatMode.all
      ? jumpToIndex(s, s.entries.length - 1)
      : s;

  QueueState toggleShuffle(QueueState s, {int seed = 0}) {
    final entries = s.entries.toList();
    final order = {for (final (i, id) in s.originalOrderIds.indexed) id: i};
    final random = Random(seed);
    for (final lane in [QueueLane.context, QueueLane.autoplay]) {
      final slots = [
        for (var i = s.currentIndex + 1; i < entries.length; i++)
          if (entries[i].lane == lane) i,
      ];
      final values = slots.map((i) => entries[i]).toList();
      if (s.shuffleEnabled) {
        values.sort(
          (a, b) => (order[a.entryId] ?? order.length).compareTo(
            order[b.entryId] ?? order.length,
          ),
        );
      } else {
        values.shuffle(random);
      }
      for (final (i, slot) in slots.indexed) {
        entries[slot] = values[i];
      }
    }
    return s.copyWith(
      entries: entries,
      shuffleEnabled: !s.shuffleEnabled,
      originalOrderIds: s.shuffleEnabled ? [] : s.entries.map((e) => e.entryId),
      revision: s.revision + 1,
    );
  }

  QueueState cycleRepeat(QueueState s) => s.copyWith(
    repeatMode:
        RepeatMode.values[(s.repeatMode.index + 1) % RepeatMode.values.length],
    revision: s.revision + 1,
  );

  QueueState setAutoplay(QueueState s, bool enabled) {
    if (s.autoplayEnabled == enabled) return s;
    return _write(s.copyWith(autoplayEnabled: enabled), [
      for (final (i, e) in s.entries.indexed)
        if (enabled || i <= s.currentIndex || e.lane != QueueLane.autoplay) e,
    ], s.currentIndex);
  }

  QueueState clearUpcoming(QueueState s) =>
      _write(s, s.entries.take(s.currentIndex + 1).toList(), s.currentIndex);
  QueueState restoreFromSnapshot(QueueState snapshot) => snapshot;
  QueueState restoreUndo(QueueState current, QueueState before) =>
      restoreFromSnapshot(before.copyWith(revision: current.revision + 1));
}
