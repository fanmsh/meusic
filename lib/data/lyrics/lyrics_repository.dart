import 'dart:async';

import 'package:dio/dio.dart';

import '../../core/utils/result.dart';
import '../db/meusic_database.dart';
import '../innertube/ytmusic_repository.dart';
import '../models/lyrics_models.dart';
import '../models/track.dart';
import 'lyrics_providers.dart';

typedef LyricsSelection = ({LyricsDocument document, int offsetMs});
typedef _JobKey = (String, LyricsProviderId?);

class LyricsRepository {
  LyricsRepository(
    this._db,
    Iterable<LyricsProvider> providers, {
    DateTime Function()? now,
  }) : _providers = {for (final provider in providers) provider.id: provider},
       _now = now ?? DateTime.now;
  final MeusicDatabase _db;
  final Map<LyricsProviderId, LyricsProvider> _providers;
  final DateTime Function() _now;
  final _inFlight = <_JobKey, Future<Result<LyricsSelection>>>{};
  final _generations = <String, int>{};
  final _preferenceWrites = <String, Future<void>>{};
  final _tokens = <String, Set<CancelToken>>{};

  Future<Result<LyricsSelection>> fetch(Track track) => _start(track, null);
  Future<Result<LyricsSelection>> fetchFromProvider(
    Track track,
    LyricsProviderId provider,
  ) async {
    final key = (track.id, provider);
    if (_inFlight[key] case final Future<Result<LyricsSelection>> existing) {
      return existing;
    }
    cancel(track.id);
    return _start(track, provider);
  }

  Future<Result<LyricsSelection>> _start(
    Track track,
    LyricsProviderId? provider,
  ) {
    final key = (track.id, provider);
    if (_inFlight[key] case final Future<Result<LyricsSelection>> existing) {
      return existing;
    }
    final generation = _generations[track.id] ?? 0;
    late final Future<Result<LyricsSelection>> job;
    job = _lookup(track, provider, generation).whenComplete(() {
      if (identical(_inFlight[key], job)) _inFlight.remove(key);
    });
    return _inFlight[key] = job;
  }

  bool _current(String trackId, int generation) =>
      (_generations[trackId] ?? 0) == generation;
  void cancel(String trackId) {
    _generations[trackId] = (_generations[trackId] ?? 0) + 1;
    for (final token in _tokens.remove(trackId) ?? const <CancelToken>{}) {
      token.cancel();
    }
    _inFlight.removeWhere((k, _) => k.$1 == trackId);
  }

  Future<Result<LyricsSelection>> _lookup(
    Track track,
    LyricsProviderId? only,
    int generation,
  ) async {
    try {
      final prefs = await _db.getLyricsPreference(track.id);
      if (!_current(track.id, generation)) {
        return const Result.failure(
          UnavailableFailure('Lyrics request superseded.'),
        );
      }
      final preferred = only ?? prefs?.preferredProvider;
      final providers = only == null
          ? _providers.values
          : [_providers[only]].whereType<LyricsProvider>();
      if (providers.isEmpty) {
        return const Result.failure(
          UnavailableFailure('Lyrics provider is not configured.'),
        );
      }
      final results = await Future.wait(
        providers.map((provider) => _provider(track, provider, generation)),
      );
      if (!_current(track.id, generation)) {
        return const Result.failure(
          UnavailableFailure('Lyrics request superseded.'),
        );
      }
      final documents = results
          .whereType<Success<LyricsDocument>>()
          .map((r) => r.value)
          .toList();
      final positive = documents
          .where((d) => d.granularity != LyricsGranularity.none)
          .toList();
      positive.sort((a, b) {
        if ((a.provider == preferred) != (b.provider == preferred)) {
          return a.provider == preferred ? -1 : 1;
        }
        final score = a.granularity.index.compareTo(b.granularity.index);
        return score == 0
            ? a.provider.index.compareTo(b.provider.index)
            : score;
      });
      final doc = positive.firstOrNull ?? documents.firstOrNull;
      if (doc == null) {
        return Result.failure(
          results.whereType<Failure<LyricsDocument>>().first.failure,
        );
      }
      if (only != null) {
        await _updatePreference(
          track.id,
          (existing) => _current(track.id, generation)
              ? LyricsPreference(
                  trackId: track.id,
                  preferredProvider: only,
                  offsetMs: existing?.offsetMs ?? 0,
                )
              : null,
        );
      }
      final latest = await _db.getLyricsPreference(track.id);
      if (!_current(track.id, generation)) {
        return const Result.failure(
          UnavailableFailure('Lyrics request superseded.'),
        );
      }
      return Result.success((document: doc, offsetMs: latest?.offsetMs ?? 0));
    } on Exception catch (e) {
      return Result.failure(requestFailure(e));
    }
  }

  Future<Result<LyricsDocument>> _provider(
    Track track,
    LyricsProvider p,
    int generation,
  ) async {
    final key = '${track.id}:${p.id.name}';
    final token = CancelToken();
    try {
      final cached = await _db.getLyricsCache(key, now: _now());
      if (!_current(track.id, generation)) {
        return const Result.failure(
          UnavailableFailure('Lyrics request superseded.'),
        );
      }
      if (cached != null) return Result.success(cached.document);
      _tokens.putIfAbsent(track.id, () => {}).add(token);
      final document =
          await Future.any<LyricsDocument>([
            p.fetch(track, cancelToken: token),
            token.whenCancel.then<LyricsDocument>((error) => throw error),
          ]).timeout(
            const Duration(seconds: 8),
            onTimeout: () {
              token.cancel();
              throw TimeoutException('Lyrics provider timed out.');
            },
          );
      if (!_current(track.id, generation)) {
        return const Result.failure(
          UnavailableFailure('Lyrics request superseded.'),
        );
      }
      final fetched = _now();
      await _db.saveLyricsCache(
        LyricsCacheEntry(
          cacheKey: key,
          document: document,
          fetchedAt: fetched,
          expiresAt: fetched.add(
            Duration(
              hours: document.granularity == LyricsGranularity.none ? 24 : 168,
            ),
          ),
        ),
      );
      return Result.success(document);
    } on Exception catch (e) {
      return Result.failure(requestFailure(e));
    } finally {
      final active = _tokens[track.id];
      active?.remove(token);
      if (active?.isEmpty == true) _tokens.remove(track.id);
    }
  }

  Future<void> _updatePreference(
    String trackId,
    LyricsPreference? Function(LyricsPreference?) update,
  ) {
    final before = _preferenceWrites[trackId] ?? Future<void>.value();
    final write = before.then((_) async {
      final next = update(await _db.getLyricsPreference(trackId));
      if (next != null) await _db.saveLyricsPreference(next);
    });
    late final Future<void> tail;
    tail = write
        .then<void>((_) {}, onError: (Object _, StackTrace _) {})
        .whenComplete(() {
          if (identical(_preferenceWrites[trackId], tail)) {
            _preferenceWrites.remove(trackId);
          }
        });
    _preferenceWrites[trackId] = tail;
    return write;
  }

  Future<void> saveOffset(String trackId, int offsetMs) => _updatePreference(
    trackId,
    (prefs) => LyricsPreference(
      trackId: trackId,
      preferredProvider: prefs?.preferredProvider,
      offsetMs: offsetMs,
    ),
  );
}
