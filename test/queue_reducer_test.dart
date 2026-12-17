import 'package:flutter_test/flutter_test.dart';
import 'package:meusic/audio/queue_reducer.dart';
import 'package:meusic/data/models/queue_models.dart';
import 'package:meusic/data/models/track.dart';

Track song(String id) => Track(id: id, title: id, source: TrackSource.ytMusic);
List<String> titles(QueueState s) => s.entries.map((e) => e.track.id).toList();

void main() {
  const reducer = QueueReducer();
  final a = song('a'),
      b = song('b'),
      c = song('c'),
      x = song('x'),
      y = song('y');

  test('undoing one removal preserves subsequent playback and queue edits', () {
    final initial = reducer.setQueueAndPlay(QueueState(), [a, b, c]);
    final removed = initial.entries[1];
    var edited = reducer.removeAt(initial, 1);
    edited = reducer.next(edited);
    edited = reducer.playNext(edited, [x]);
    final restored = reducer.restoreUpcomingEntry(edited, removed, 1);
    expect(restored.currentEntry?.track, c);
    expect(titles(restored), ['a', 'c', 'x', 'b']);
    expect(restored.entries.last.entryId, removed.entryId);
    expect(reducer.restoreUpcomingEntry(restored, removed, 1), same(restored));
  });

  test('each occurrence has its own UUID and input is immutable', () {
    final original = QueueState();
    final state = reducer.setQueueAndPlay(original, [a, a, b]);
    expect(original.entries, isEmpty);
    expect(titles(state), ['a', 'a', 'b']);
    expect(state.entries.map((e) => e.entryId).toSet(), hasLength(3));
    expect(state.entries.first.entryId, matches(RegExp(r'^[\da-f-]{36}$')));
    expect(() => state.entries.clear(), throwsUnsupportedError);
  });

  test('history then current then manual, context and autoplay', () {
    var state = reducer.setQueueAndPlay(QueueState(), [a, b, c], index: 1);
    state = reducer.appendAutoplayTracks(state, [y, a, y]);
    state = reducer.addToQueue(state, [x]);
    state = reducer.playNext(state, [a, b]);
    expect(titles(state), ['a', 'b', 'a', 'b', 'x', 'c', 'y']);
    expect(state.entries.map((e) => e.lane), [
      QueueLane.history,
      QueueLane.context,
      QueueLane.user,
      QueueLane.user,
      QueueLane.user,
      QueueLane.context,
      QueueLane.autoplay,
    ]);
    state = reducer.next(state);
    expect(state.currentEntry!.track, a);
    expect(
      state.entries.take(2).map((e) => e.lane),
      everyElement(QueueLane.history),
    );
  });

  test(
    'reorder is scoped to upcoming and remove/undo restores occurrence IDs',
    () {
      var state = reducer.setQueueAndPlay(QueueState(), [a, b, c]);
      state = reducer.addToQueue(state, [x, y]);
      final before = state;
      expect(identical(reducer.reorder(state, 0, 3), state), isTrue);
      state = reducer.reorder(state, 2, 1);
      expect(titles(state), ['a', 'y', 'x', 'b', 'c']);
      final removed = reducer.removeAt(state, 1);
      expect(titles(removed), ['a', 'x', 'b', 'c']);
      final restored = reducer.restoreUndo(removed, state);
      expect(
        restored.entries.map((e) => e.entryId),
        state.entries.map((e) => e.entryId),
      );
      expect(restored.revision, greaterThan(removed.revision));
      expect(titles(before), ['a', 'x', 'y', 'b', 'c']);
    },
  );

  test('shuffle preserves current and manual entries and unshuffle restores context', () {
    final initial = reducer.addToQueue(
      reducer.setQueueAndPlay(QueueState(), [a, b, c, y, x], index: 1),
      [a],
    );
    final shuffled = reducer.toggleShuffle(initial, seed: 3);
    expect(shuffled.currentEntry!.entryId, initial.currentEntry!.entryId);
    expect(shuffled.entries[2].entryId, initial.entries[2].entryId);
    expect(
      shuffled.entries.skip(3).map((e) => e.entryId).toSet(),
      initial.entries.skip(3).map((e) => e.entryId).toSet(),
    );
    expect(titles(reducer.toggleShuffle(shuffled)), titles(initial));
  });

  test('repeat off stops, all wraps, one repeats only automatic advance', () {
    final first = reducer.setQueueAndPlay(QueueState(), [a, b]);
    final last = reducer.next(first);
    expect(identical(reducer.next(last), last), isTrue);
    final all = reducer.cycleRepeat(last);
    expect(reducer.next(all).currentEntry!.track, a);
    final one = reducer.cycleRepeat(all);
    expect(reducer.next(one).currentEntry!.entryId, one.currentEntry!.entryId);
    expect(reducer.next(one).revision, greaterThan(one.revision));
    expect(
      reducer
          .next(
            reducer.cycleRepeat(first).copyWith(repeatMode: RepeatMode.one),
            automatic: false,
          )
          .currentEntry!
          .track,
      b,
    );
    expect(reducer.cycleRepeat(one).repeatMode, RepeatMode.off);
  });

  test('autoplay disable and refill never remove manual occurrences', () {
    var state = reducer.addToQueue(reducer.setQueueAndPlay(QueueState(), [a]), [
      b,
      b,
    ]);
    final manual = state.entries.skip(1).map((e) => e.entryId).toList();
    state = reducer.appendAutoplayTracks(state, [x, y]);
    state = reducer.setAutoplay(state, false);
    expect(titles(state), ['a', 'b', 'b']);
    expect(reducer.appendAutoplayTracks(state, [x]), same(state));
    state = reducer.appendAutoplayTracks(reducer.setAutoplay(state, true), [
      b,
      x,
    ]);
    expect(state.entries.skip(1).take(2).map((e) => e.entryId), manual);
    expect(titles(state), ['a', 'b', 'b', 'x']);
  });
}
