import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/result.dart';
import '../data/lyrics/lyrics_repository.dart';
import '../data/models/lyrics_models.dart';
import '../data/models/track.dart';
import 'core_providers.dart';
import 'player_providers.dart';

final lyricsViewProvider =
    AsyncNotifierProvider.autoDispose<LyricsController, LyricsSelection?>(
      LyricsController.new,
    );

class LyricsController extends AsyncNotifier<LyricsSelection?> {
  int _request = 0;

  LyricsSelection _unwrap(Result<LyricsSelection> result) =>
      result.fold((value) => value, (error) => throw error);

  @override
  Future<LyricsSelection?> build() async {
    _request++;
    final track = ref.watch(currentTrackProvider);
    if (track == null) return null;
    final repo = await ref.watch(lyricsRepositoryProvider.future);
    if (!ref.mounted || ref.read(currentTrackProvider)?.id != track.id) {
      return null;
    }
    ref.onDispose(() {
      _request++;
      repo.cancel(track.id);
    });
    return _unwrap(await repo.fetch(track));
  }

  Future<void> switchProvider(LyricsProviderId provider) async {
    final track = ref.read(currentTrackProvider);
    if (track == null) return;
    final request = ++_request;
    state = const AsyncLoading();
    final result = await AsyncValue.guard(
      () async => _unwrap(
        await (await ref.read(lyricsRepositoryProvider.future))
            .fetchFromProvider(track, provider),
      ),
    );
    if (ref.mounted &&
        request == _request &&
        ref.read(currentTrackProvider)?.id == track.id) {
      state = result;
    }
  }

  Future<void> saveOffset(int offsetMs) async {
    final Track? track = ref.read(currentTrackProvider);
    if (track == null) return;
    final next = offsetMs.clamp(-2000, 2000);
    final previous = state.value;
    if (previous != null) {
      state = AsyncData((document: previous.document, offsetMs: next));
    }
    try {
      await (await ref.read(lyricsRepositoryProvider.future))
          .saveOffset(track.id, next);
    } catch (_) {
      if (ref.mounted &&
          ref.read(currentTrackProvider)?.id == track.id &&
          identical(state.value?.document, previous?.document) &&
          state.value?.offsetMs == next) {
        state = AsyncData(previous);
      }
    }
  }
}

final activeLyricLineProvider = Provider.autoDispose<LyricLine?>((ref) {
  final selected = ref.watch(lyricsViewProvider).value;
  if (selected == null) return null;
  final position =
      (ref.watch(positionProvider).value ?? Duration.zero).inMilliseconds -
      selected.offsetMs;
  final lines = selected.document.lines;
  for (final line in lines.reversed) {
    final start = line.startMs, end = line.endMs;
    if (start != null && start <= position && (end == null || position < end)) {
      return line;
    }
  }
  return null;
});
