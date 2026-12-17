import 'dart:io';

import 'package:dio/dio.dart';

import '../../core/constants/innertube_clients.dart';
import '../../core/utils/result.dart';
import '../models/catalog_models.dart';
import 'innertube_client.dart' as api;
import 'innertube_parser.dart';

MeusicFailure requestFailure(Object error) {
  if (error is MeusicFailure) return error;
  if (error is FormatException) {
    return const ParseFailure('Invalid server response.');
  }
  if (error is SocketException ||
      (error is DioException &&
          (error.error is SocketException ||
              error.type == DioExceptionType.connectionError))) {
    return const OfflineFailure();
  }
  if (error is DioException) {
    final status = error.response?.statusCode;
    if (status == 429) {
      final retry = error.response?.headers.value('retry-after');
      final seconds = int.tryParse(retry ?? '');
      DateTime? retryAt;
      if (retry != null && seconds == null) {
        try {
          retryAt = HttpDate.parse(retry);
        } on FormatException {
          /* Invalid header. */
        }
      }
      final wait = retryAt?.difference(DateTime.now());
      return RateLimitedFailure(
        retryAfter: seconds != null
            ? Duration(seconds: seconds)
            : wait != null && !wait.isNegative
            ? wait
            : null,
      );
    }
    if (status == 404 || status == 410) return const UnavailableFailure();
    return NetworkFailure('Request failed.', statusCode: status);
  }
  return const NetworkFailure('Request could not be completed.');
}

class YtMusicRepository {
  YtMusicRepository(
    this.client, {
    this.parser = const InnerTubeParser(),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;
  final api.InnerTubeClient client;
  final InnerTubeParser parser;
  final DateTime Function() _now;
  final _cache = <Object, ({Object value, DateTime timestamp})>{};

  Future<Result<T>> _page<T extends Object>(
    Object key,
    Future<T> Function() load,
  ) async {
    final existing = _cache.remove(key);
    if (existing != null &&
        _now().difference(existing.timestamp) < const Duration(minutes: 5) &&
        existing.value is T) {
      _cache[key] = existing;
      return Result.success(existing.value as T);
    }
    try {
      final value = await load();
      _cache.remove(key);
      _cache[key] = (value: value, timestamp: _now());
      while (_cache.length > 60) {
        _cache.remove(_cache.keys.first);
      }
      return Result.success(value);
    } on Exception catch (error) {
      return Result.failure(requestFailure(error));
    }
  }

  Future<Result<BrowsePage>> browse(
    String id, {
    String? params,
    String? continuation,
  }) => _page(
    ('browse', id, params, continuation),
    () async => parser.browse(
      await client.browse(id, params: params, continuation: continuation),
    ),
  );
  void invalidateHome() => _cache.removeWhere(
    (key, _) =>
        key is (String, String, String?, String?) &&
        key.$1 == 'browse' &&
        key.$2 == MusicBrowseIds.home,
  );

  void invalidateExplore() => _cache.removeWhere(
    (key, _) =>
        key == 'moods' ||
        (key is (String, String, String?, String?) &&
            key.$1 == 'browse' &&
            (key.$2 == MusicBrowseIds.newReleases ||
                key.$2 == MusicBrowseIds.charts)),
  );

  Future<Result<BrowsePage>> home({String? continuation}) =>
      browse(MusicBrowseIds.home, continuation: continuation);
  Future<Result<BrowsePage>> newReleases({String? continuation}) =>
      browse(MusicBrowseIds.newReleases, continuation: continuation);
  Future<Result<BrowsePage>> charts({String? continuation}) => browse(
    MusicBrowseIds.charts,
    params: MusicBrowseIds.chartsExploreParams,
    continuation: continuation,
  );
  Future<Result<List<MoodSection>>> moods() => _page(
    'moods',
    () async =>
        parser.moods(await client.browse(MusicBrowseIds.moodsAndGenres)),
  );
  Future<Result<SearchResults>> search(
    String query, {
    SearchFilter filter = SearchFilter.all,
    String? continuation,
  }) => _page(
    ('search', query, filter, continuation),
    () async => parser.search(
      await client.search(query, filter: filter, continuation: continuation),
      query,
      filter,
    ),
  );
  Future<Result<List<SearchSuggestion>>> suggestions(String input) => _page((
    'suggest',
    input,
  ), () async => parser.suggestions(await client.suggestions(input)));
  Future<Result<ArtistDetail>> artist(String id) => _page((
    'artist',
    id,
  ), () async => parser.artist(await client.browse(id), id));
  Future<Result<AlbumDetail>> album(String id) => _page((
    'album',
    id,
  ), () async => parser.album(await client.browse(id), id));
  Future<Result<PlaylistDetail>> playlist(String id, {String? continuation}) =>
      _page(
        ('playlist', id, continuation),
        () async => parser.playlist(
          await client.browse(
            id.startsWith('VL') || id.startsWith('FE') ? id : 'VL$id',
            continuation: continuation,
          ),
          id,
        ),
      );
  Future<Result<BrowsePage>> radio(
    String videoId, {
    String? playlistId,
    String? continuation,
  }) => _page(
    ('radio', videoId, playlistId, continuation),
    () async => parser.radio(
      await client.next(
        videoId,
        playlistId: playlistId ?? 'RDAMVM$videoId',
        continuation: continuation,
      ),
    ),
  );
}
