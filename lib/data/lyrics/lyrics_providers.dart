import 'package:dio/dio.dart';

import '../../core/utils/formatters.dart';
import '../../core/utils/result.dart';
import '../innertube/innertube_client.dart';
import '../innertube/json_read.dart';
import '../models/lyrics_models.dart';
import '../models/track.dart';
import 'lyrics_parsers.dart';

abstract interface class LyricsProvider {
  LyricsProviderId get id;
  Future<LyricsDocument> fetch(Track track, {CancelToken? cancelToken});
}

abstract class _HttpLyrics implements LyricsProvider {
  const _HttpLyrics(this.http);
  final Dio http;
  LyricsParsers parser(Track track) =>
      LyricsParsers(track.id, id, durationMs: track.durationMs);
  String artist(Track track) =>
      track.artists.firstOrNull?.name ??
      MeusicFormatters.artistList(track.artists);
  Future<Object?> get(
    String url,
    Map<String, Object?> params,
    CancelToken? token, {
    Map<String, String>? headers,
  }) async {
    final response = await http.get<Object?>(
      url,
      queryParameters: params,
      cancelToken: token,
      options: Options(
        headers: headers,
        validateStatus: (s) => s == 404 || s == 200,
      ),
    );
    return response.statusCode == 404 ? null : response.data;
  }
}

class LyricsPlusProvider extends _HttpLyrics {
  const LyricsPlusProvider(super.http);
  @override
  LyricsProviderId get id => LyricsProviderId.lyricsPlus;
  @override
  Future<LyricsDocument> fetch(Track track, {CancelToken? cancelToken}) async {
    return parser(track).kpoe(
      await get('https://lyricsplus.binimum.org/v2/lyrics/get', {
        'title': track.title,
        'artist': artist(track),
        'album': ?track.album?.title,
        if (track.durationMs case final int ms) 'duration': ms / 1000,
      }, cancelToken),
    );
  }
}

class UnisonLyricsProvider extends _HttpLyrics {
  const UnisonLyricsProvider(super.http);
  @override
  LyricsProviderId get id => LyricsProviderId.unison;
  @override
  Future<LyricsDocument> fetch(Track track, {CancelToken? cancelToken}) async {
    final parse = parser(track);
    const endpoint = 'https://unison.betterlyrics.org/lyrics';
    Object? reply;
    if (track.source == TrackSource.ytMusic) {
      reply = await get(endpoint, {'v': track.id}, cancelToken);
    }
    reply ??= await get(endpoint, {
      'song': track.title,
      'artist': artist(track),
      'album': ?track.album?.title,
      if (track.durationMs case final int ms) 'duration': (ms / 1000).round(),
    }, cancelToken);
    final root = object(reply);
    final data = object(root['data'] ?? reply);
    final content = string(data['lyrics']) ?? '';
    return switch (string(data['format'])?.toLowerCase()) {
      'ttml' || 'aaml' => parse.ttml(content),
      'lrc' || 'elrc' => parse.lrc(content),
      'plain' || 'text' => parse.plain(content),
      _ when content.trimLeft().startsWith('<') => parse.ttml(content),
      _ => parse.lrc(content),
    };
  }
}

class LrclibProvider extends _HttpLyrics {
  const LrclibProvider(super.http);
  @override
  LyricsProviderId get id => LyricsProviderId.lrclib;
  static const _url = 'https://lrclib.net/api';
  static const _headers = {'User-Agent': 'Meusic/0.1.0'};

  @override
  Future<LyricsDocument> fetch(Track track, {CancelToken? cancelToken}) async {
    final parse = parser(track);
    final duration = track.durationMs;
    final params = {
      'track_name': track.title,
      'artist_name': artist(track),
      'album_name': ?track.album?.title,
    };
    bool match(JsonMap row) {
      if (row.isEmpty) return false;
      if (duration == null) return true;
      final remote = number(row['duration']);
      return remote != null && (remote * 1000 - duration).abs() <= 5000;
    }

    JsonMap found = const {};
    if (duration != null && track.album != null) {
      found = object(
        await get(
          '$_url/get',
          {...params, 'duration': (duration / 1000).round()},
          cancelToken,
          headers: _headers,
        ),
      );
    }
    if (!match(found)) {
      final candidates = array(
        await get('$_url/search', params, cancelToken, headers: _headers),
      ).map(object).where(match).toList();
      if (duration != null) {
        candidates.sort(
          (a, b) => (number(a['duration'])! * 1000 - duration).abs().compareTo(
            (number(b['duration'])! * 1000 - duration).abs(),
          ),
        );
      }
      found = candidates.firstOrNull ?? const {};
    }
    if (found['instrumental'] == true) {
      return parse.document(LyricsGranularity.instrumental);
    }
    final synced = parse.lrc(string(found['syncedLyrics']) ?? '');
    return synced.lines.isNotEmpty
        ? synced
        : parse.plain(string(found['plainLyrics']) ?? '');
  }
}

class YouTubeMusicLyricsProvider implements LyricsProvider {
  const YouTubeMusicLyricsProvider(this.client);
  final InnerTubeClient client;
  @override
  LyricsProviderId get id => LyricsProviderId.ytMusic;

  @override
  Future<LyricsDocument> fetch(Track track, {CancelToken? cancelToken}) async {
    final parser = LyricsParsers(track.id, id, durationMs: track.durationMs);
    if (track.source != TrackSource.ytMusic) {
      return parser.document(LyricsGranularity.none);
    }
    final next = await client.next(
      track.id,
      anonymous: true,
      cancelToken: cancelToken,
    );
    final tabs = fields(next, 'tabRenderer').map(object);
    final browseId = tabs
        .map((tab) => string(field(tab, 'browseId')))
        .whereType<String>()
        .where((id) => id.startsWith('MPLY'))
        .firstOrNull;
    if (browseId == null) return parser.document(LyricsGranularity.none);

    try {
      final mobile = await client.lyricsBrowse(
        browseId,
        cancelToken: cancelToken,
      );
      final timed = field(mobile, 'timedLyricsModel');
      final lines = <LyricLine>[];
      final timings = array(
        field(timed, 'timedLyricsData') ??
            field(timed, 'lines') ??
            field(timed, 'lyricsData'),
      );
      for (final (i, entry) in timings.indexed) {
        final row = object(entry);
        final range = row['cueRange'] ?? row['timing'] ?? row;
        final start = number(
          field(range, 'startTimeMilliseconds') ?? field(range, 'startMs'),
        )?.round();
        final end = number(
          field(range, 'endTimeMilliseconds') ?? field(range, 'endMs'),
        )?.round();
        final lyric = textOf(row['lyricLine'] ?? row['text'] ?? row['line']);
        if (lyric != null) {
          lines.add(
            LyricLine(id: '$i', text: lyric, startMs: start, endMs: end),
          );
        }
      }
      if (lines.isNotEmpty) {
        lines.sort((a, b) => (a.startMs ?? 0).compareTo(b.startMs ?? 0));
        final synced = lines.any((line) => line.startMs != null);
        return parser.document(
          synced ? LyricsGranularity.line : LyricsGranularity.plain,
          lines,
        );
      }
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) rethrow;
      // The anonymous mobile endpoint can fail independently of the web browse.
    } on ParseFailure {
      // A malformed mobile response does not preclude a web lyric shelf.
    }
    if (cancelToken?.isCancelled == true) {
      return parser.document(LyricsGranularity.none);
    }
    final web = await client.browse(
      browseId,
      anonymous: true,
      cancelToken: cancelToken,
    );
    final shelf = object(field(web, 'musicDescriptionShelfRenderer'));
    return parser.plain(textOf(shelf['description']) ?? '');
  }
}
