import 'package:flutter_test/flutter_test.dart';
import 'package:meusic/audio/stream_starvation_detector.dart';

void main() {
  late StreamStarvationDetector detector;
  setUp(() => detector = StreamStarvationDetector());

  bool sample(
    int seconds, {
    bool buffering = true,
    bool loaded = true,
    bool playing = true,
    int position = 15,
  }) => detector.observe(
    now: Duration(seconds: seconds),
    position: Duration(seconds: position),
    buffering: buffering,
    loaded: loaded,
    playing: playing,
  );

  bool entry(int seconds) {
    sample(seconds, buffering: false);
    return sample(seconds);
  }

  test('loads and seeks clear the window and restart the grace period', () {
    detector.reset(Duration.zero, newPlay: true);
    expect(entry(1), isFalse);
    expect(entry(4), isFalse);
    expect(sample(5), isFalse);
    expect(entry(6), isFalse);
    expect(entry(7), isFalse);
    detector.reset(const Duration(seconds: 10));
    expect(entry(11), isFalse);
    expect(entry(14), isFalse);
    expect(entry(15), isFalse);
    expect(entry(16), isFalse);
    expect(entry(17), isTrue);
  });

  test('counts distinct eligible entries within the 30 second window', () {
    expect(sample(5, position: 5), isFalse);
    sample(6, buffering: false);
    expect(sample(6, loaded: false), isFalse);
    sample(7, buffering: false);
    expect(sample(7, playing: false), isFalse);
    expect(entry(8), isFalse);
    expect(sample(9), isFalse);
    expect(entry(39), isFalse);
    expect(entry(40), isFalse);
    expect(entry(69), isTrue);
  });

  test('caps reloads per play, including across a reload or seek', () {
    expect(entry(6), isFalse);
    expect(entry(7), isFalse);
    expect(entry(8), isTrue);
    detector.reset(const Duration(seconds: 8));
    expect(entry(13), isFalse);
    expect(entry(14), isFalse);
    expect(entry(15), isTrue);
    detector.reset(const Duration(seconds: 15));
    for (final second in [20, 21, 22, 23]) {
      expect(entry(second), isFalse);
    }
    detector.reset(const Duration(seconds: 30), newPlay: true);
    expect(entry(35), isFalse);
    expect(entry(36), isFalse);
    expect(entry(37), isTrue);
  });
}
