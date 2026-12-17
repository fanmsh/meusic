import 'package:dio/dio.dart';

import '../../core/utils/result.dart';
import '../innertube/ytmusic_repository.dart' show requestFailure;
import '../models/catalog_models.dart';
import '../models/track.dart';

final _duration = RegExp(
  r'^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)(?:\.(\d+))?S)?)?$',
);

int? parseIso8601DurationMs(String? iso) {
  if (iso == null) return null;
  final match = _duration.firstMatch(iso);
  if (match == null ||
      match.end != iso.length ||
      iso == 'P' ||
      iso.endsWith('T')) {
    return null;
  }
  BigInt units(int group) => BigInt.parse(match[group] ?? '0');
  final fraction = (match[5] ?? '').padRight(3, '0').substring(0, 3);
  final ms =
      units(1) * BigInt.from(86400000) +
      units(2) * BigInt.from(3600000) +
      units(3) * BigInt.from(60000) +
      units(4) * BigInt.from(1000) +
      BigInt.parse(fraction);
  return ms.isValidInt ? ms.toInt() : null;
}

final _playlistId = RegExp(
  r'^(?:LL|(?:PL|OLAK|RDCLAK|VL|UU|FL|RD)[A-Za-z0-9_-]{1,126})$',
);

String? extractYouTubePlaylistId(String input) {
  final value = input.trim();
  String? valid(String? id) =>
      id != null && _playlistId.firstMatch(id)?.end == id.length ? id : null;
  if (valid(value) case final id?) return id;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !const {'http', 'https'}.contains(uri.scheme) ||
      uri.userInfo.isNotEmpty ||
      !const {
        'youtube.com',
        'www.youtube.com',
        'm.youtube.com',
        'music.youtube.com',
        'youtu.be',
      }.contains(uri.host)) {
    return null;
  }
  try {
    final ids = uri.queryParametersAll['list'];
    return ids?.length == 1 ? valid(ids!.single) : null;
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

JsonMap _map(Object? value) => value is JsonMap ? value : const {};
Iterable<JsonMap> _items(Object? value) =>
    value is List ? value.whereType<JsonMap>() : const [];
String? _string(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

String? _bestThumbnail(JsonMap snippet) {
  final thumbnails = _map(snippet['thumbnails']);
  for (final size in const [
    'maxres',
    'standard',
    'high',
    'medium',
    'default',
  ]) {
    if (_string(_map(thumbnails[size])['url']) case final url?) return url;
  }
  return null;
}

class YouTubeDataApi {
  YouTubeDataApi(this._http);
  final Dio _http;
  static const _base = 'https://www.googleapis.com/youtube/v3/';
  static const _part = 'snippet,contentDetails';

  Future<JsonMap> _get(String endpoint, String token, JsonMap query) async {
    final response = await _http.get<JsonMap>(
      '$_base$endpoint',
      queryParameters: query,
      options: Options(
        headers: {'Authorization': 'Bearer $token'},
        followRedirects: false,
      ),
    );
    return response.data ??
        (throw const FormatException('Empty YouTube response.'));
  }

  Future<Result<T>> _request<T>(Future<T> Function() load) async {
    try {
      return Result.success(await load());
    } on Exception catch (error) {
      if (error is DioException) {
        final response = error.response;
        switch (response?.statusCode) {
          case 401:
            return const Failure(
              AuthRequiredFailure(
                'Google session expired. Please sign in again.',
              ),
            );
          case 403:
            final body = _map(_map(response?.data)['error']);
            final reasons = _items(body['errors'])
                .map((item) => item['reason'])
                .toSet();
            return Failure(
              NetworkFailure(switch (reasons) {
                _
                    when reasons.contains('quotaExceeded') ||
                        reasons.contains('dailyLimitExceeded') =>
                  'YouTube Data API quota exceeded. Try again after the quota resets or check quotas in Google Cloud.',
                _ when reasons.contains('accessNotConfigured') => 'Enable YouTube Data API v3 in the Google Cloud project for your Web Client ID, then retry.',
                _ => 'YouTube denied access. Check that the account can view this playlist and that YouTube read-only access was granted.',
              }, statusCode: 403),
            );
          case 404:
            return const Failure(
              UnavailableFailure('This YouTube playlist is unavailable.'),
            );
        }
      }
      return Result.failure(requestFailure(error));
    }
  }

  Future<Result<BrowsePage>> fetchMyPlaylists({
    required String accessToken,
    String? pageToken,
  }) => _request(() async {
    final body = await _get('playlists', accessToken, {
      'part': _part,
      'mine': 'true',
      'maxResults': 50,
      'pageToken': ?pageToken,
    });
    final items = <CatalogItem>[];
    for (final item in _items(body['items'])) {
      final id = _string(item['id']);
      final snippet = _map(item['snippet']);
      final title = _string(snippet['title']);
      if (id == null || title == null) continue;
      final count = _map(item['contentDetails'])['itemCount'];
      items.add(
        CatalogItem(
          id: id,
          kind: CatalogItemKind.playlist,
          title: title,
          subtitle: '${count is int ? count : 0} tracks',
          artworkUrl: _bestThumbnail(snippet),
          browseId: id,
          playlistId: id,
        ),
      );
    }
    return BrowsePage(
      shelves: [CatalogShelf(title: 'YouTube Playlists', items: items)],
      continuationToken: _string(body['nextPageToken']),
    );
  });

  Future<Result<PlaylistDetail>> fetchPlaylistDetail({
    required String accessToken,
    required String playlistId,
    String? pageToken,
  }) => _request(() async {
    final liked = playlistId == 'LL';
    JsonMap metadata = const {};
    if (!liked && pageToken == null) {
      try {
        final body = await _get('playlists', accessToken, {
          'part': _part,
          'id': playlistId,
        });
        metadata = _map(_items(body['items']).firstOrNull?['snippet']);
      } on DioException catch (error) {
        if (error.response?.statusCode != 404) rethrow;
      }
    }
    final body = await _get(liked ? 'videos' : 'playlistItems', accessToken, {
      'part': _part,
      if (liked) 'myRating': 'like' else 'playlistId': playlistId,
      'maxResults': 50,
      'pageToken': ?pageToken,
    });
    final tracks = <Track>[];
    for (final item in _items(body['items'])) {
      final snippet = _map(item['snippet']);
      final details = _map(item['contentDetails']);
      final id = liked
          ? _string(item['id'])
          : _string(details['videoId']) ??
                _string(_map(snippet['resourceId'])['videoId']);
      final title = _string(snippet['title']);
      if (id == null ||
          title == null ||
          title == 'Deleted video' ||
          title == 'Private video') {
        continue;
      }
      final artist =
          (liked ? null : _string(snippet['videoOwnerChannelTitle'])) ??
          _string(snippet['channelTitle']);
      tracks.add(
        Track(
          id: id,
          source: TrackSource.ytMusic,
          title: title,
          artists: [if (artist != null) ArtistRef(name: artist)],
          artworkUrl: _bestThumbnail(snippet),
          durationMs: liked
              ? parseIso8601DurationMs(_string(details['duration']))
              : null,
        ),
      );
    }
    return PlaylistDetail(
      id: playlistId,
      title: liked
          ? 'Liked Videos & Music'
          : _string(metadata['title']) ?? 'YouTube Playlist',
      description: liked
          ? 'From your Google account'
          : _string(metadata['description']),
      artworkUrl: _bestThumbnail(metadata) ?? tracks.firstOrNull?.artworkUrl,
      tracks: tracks,
      continuationToken: _string(body['nextPageToken']),
    );
  });
}
