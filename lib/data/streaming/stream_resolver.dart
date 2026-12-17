import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import '../../core/constants/innertube_clients.dart' as profiles;
import '../../core/utils/result.dart';
import '../db/meusic_database.dart';
import '../innertube/innertube_client.dart';
import '../innertube/json_read.dart';
import '../innertube/ytmusic_repository.dart';
import '../models/playlist_models.dart';
import '../models/settings_models.dart';
import '../models/track.dart';

class StreamLease {
  StreamLease({
    required this.url,
    required this.clientName,
    required this.qualityLabel,
    Map<String, String> headers = const {},
    this.mimeType,
    this.bitrate,
    this.loudnessDb,
    this.expiresAt,
    this.isLocal = false,
    this.isOfflineDownload = false,
  }) : headers = Map.unmodifiable(headers);
  final Uri url;
  final Map<String, String> headers;
  final String? mimeType;
  final int? bitrate;
  final double? loudnessDb;
  final DateTime? expiresAt;
  final String clientName, qualityLabel;
  final bool isLocal, isOfflineDownload;
}

typedef ExtractedAudio = ({Uri url, String mimeType, int bitrate});
typedef _Candidate = ({
  Uri url,
  String mime,
  int bitrate,
  bool dubbed,
  double? loudness,
});

class StreamResolver {
  StreamResolver(
    this._client,
    this._db,
    this._cdn, {
    DateTime Function()? now,
    Future<List<ExtractedAudio>> Function(String)? extract,
  }) : _now = now ?? DateTime.now,
       _extract = extract ?? _extractAudio;
  final InnerTubeClient _client;
  final MeusicDatabase _db;
  final Dio _cdn;
  final DateTime Function() _now;
  final Future<List<ExtractedAudio>> Function(String) _extract;
  final _inFlight = <(String, AudioQuality), Future<Result<StreamLease>>>{};
  final _cooldown = <(String, String), DateTime>{};
  final _epochs = <String, int>{};

  static const _chain = [
    profiles.InnerTubeClients.visionOs,
    profiles.InnerTubeClients.visionOs102,
    profiles.InnerTubeClients.androidVrLegacy,
    profiles.InnerTubeClients.androidVr,
    profiles.InnerTubeClients.ios,
    profiles.InnerTubeClients.tvSimply,
    profiles.InnerTubeClients.webRemix,
  ];
  static const extractorName = 'youtube_explode';
  static String _name(profiles.InnerTubeClient client) =>
      identical(client, profiles.InnerTubeClients.androidVrLegacy) ||
          identical(client, profiles.InnerTubeClients.androidVr) ||
          identical(client, profiles.InnerTubeClients.visionOs102)
      ? '${client.name}/${client.version}'
      : client.name;
  static String _key(String id, AudioQuality q) => '$id:${q.name}';
  static String _label(int? bitrate, AudioQuality quality) =>
      bitrate == null ? quality.name : '${bitrate ~/ 1000} kbps';

  Future<Result<StreamLease>> resolve(
    Track track, {
    AudioQuality quality = AudioQuality.auto,
  }) {
    if (track.source == TrackSource.local ||
        (track.source == TrackSource.offlineDownload &&
            track.localUri != null)) {
      final path = track.localUri;
      if (path == null || path.isEmpty) {
        return Future.value(
          const Result.failure(UnavailableFailure('Local audio has no URI.')),
        );
      }
      final parsed = Uri.tryParse(path);
      final url =
          parsed != null && const {'content', 'file'}.contains(parsed.scheme)
          ? parsed
          : Uri.file(path);
      final offline = track.source == TrackSource.offlineDownload;
      return Future.value(
        Result.success(
          StreamLease(
            url: url,
            clientName: offline ? 'offline' : 'local',
            qualityLabel: offline ? 'Downloaded' : 'Local',
            isLocal: true,
            isOfflineDownload: offline,
          ),
        ),
      );
    }
    final key = (track.id, quality);
    final existing = _inFlight[key];
    if (existing != null) return existing;
    late final Future<Result<StreamLease>> flight;
    flight = _run(track, quality, _epochs[track.id] ?? 0).whenComplete(() {
      if (identical(_inFlight[key], flight)) _inFlight.remove(key);
    });
    return _inFlight[key] = flight;
  }

  Future<Result<StreamLease>> _run(
    Track track,
    AudioQuality quality,
    int epoch,
  ) async {
    try {
      final id = track.id, key = _key(track.id, quality);
      final download = await _db.getDownload(id);
      final path = download?.filePath;
      if (download?.status == DownloadStatus.completed &&
          path != null &&
          File(path).existsSync()) {
        return Result.success(
          StreamLease(
            url: Uri.file(path),
            clientName: 'offline',
            qualityLabel: 'Downloaded',
            mimeType: download?.mimeType,
            isLocal: true,
            isOfflineDownload: true,
          ),
        );
      }
      final cached = await _db.getStreamCache(
        key,
        now: _now().add(const Duration(minutes: 5)),
      );
      if ((_epochs[id] ?? 0) != epoch) {
        return const Result.failure(ExpiredLeaseFailure());
      }
      if (cached != null && !_blocked(id, cached.clientName)) {
        return Result.success(
          StreamLease(
            url: cached.url,
            clientName: cached.clientName,
            qualityLabel: _label(cached.bitrate, quality),
            headers: cached.headers,
            mimeType: cached.mimeType,
            bitrate: cached.bitrate,
            loudnessDb: cached.loudnessDb,
            expiresAt: cached.expiresAt.toUtc(),
          ),
        );
      }
      MeusicFailure? lastFailure;
      _cooldown.removeWhere((_, until) => !until.isAfter(_now()));
      var visionRefused = false;
      for (final client in _chain) {
        final primaryVision = identical(
          client,
          profiles.InnerTubeClients.visionOs,
        );
        final standbyVision = identical(
          client,
          profiles.InnerTubeClients.visionOs102,
        );
        if (standbyVision && !visionRefused) continue;
        final name = _name(client);
        if (_blocked(id, name)) continue;
        try {
          final payload = await _client.player(id, profile: client);
          final status = string(object(payload['playabilityStatus'])['status']);
          if ((primaryVision || standbyVision) &&
              status != null &&
              status != 'OK') {
            if (primaryVision) visionRefused = true;
            continue;
          }
          final streaming = object(payload['streamingData']);
          final config = object(object(payload['playerConfig'])['audioConfig']);
          final candidates = <_Candidate>[];
          for (final raw in array(streaming['adaptiveFormats'])) {
            final format = object(raw);
            final url = Uri.tryParse(string(format['url']) ?? '');
            final mime = string(format['mimeType']);
            final bitrate = number(format['bitrate'])?.toInt();
            if (url == null ||
                !_cdnUri(url) ||
                mime == null ||
                !mime.startsWith('audio/') ||
                bitrate == null ||
                bitrate <= 0) {
              continue;
            }
            final audioTrack = object(format['audioTrack']);
            final name = string(audioTrack['displayName'])?.toLowerCase() ?? '';
            final original =
                audioTrack['audioIsOriginal'] == true ||
                name.contains('original');
            final dubbed =
                !original &&
                (audioTrack['audioIsOriginal'] == false ||
                    name.contains('dubbed') ||
                    audioTrack['audioIsDefault'] == false);
            candidates.add((
              url: url,
              mime: mime,
              bitrate: bitrate,
              dubbed: dubbed,
              loudness:
                  (number(format['loudnessDb']) ?? number(config['loudnessDb']))
                      ?.toDouble(),
            ));
          }
          var allForbidden = candidates.isNotEmpty;
          candidates.sort(
            (a, b) => _score(b, quality).compareTo(_score(a, quality)),
          );
          for (final candidate in candidates) {
            final headers = _headers(candidate.url, client);
            final probe = await _probe(candidate.url, headers);
            if (_forbidden(probe)) {
              if (!primaryVision) {
                _block(id, name);
                break;
              }
              continue;
            }
            allForbidden = false;
            if (probe != 206 && probe != 200) continue;
            final lease = await _accept(
              id,
              key,
              epoch,
              candidate,
              name,
              headers,
              quality,
            );
            if (lease != null) return Result.success(lease);
          }
          if (primaryVision) visionRefused = candidates.isEmpty || allForbidden;
        } on Exception catch (error) {
          if (error is DioException) {
            final status = error.response?.statusCode;
            if (primaryVision) {
              visionRefused =
                  status != null &&
                  status >= 400 &&
                  status < 500 &&
                  status != 429;
            } else if (_forbidden(status)) {
              _block(id, name);
            }
          }
          lastFailure = requestFailure(error);
        }
      }
      if (!_blocked(id, extractorName)) {
        try {
          final extracted = await _extract(id)
              .timeout(const Duration(seconds: 20));
          final candidates = <_Candidate>[
            for (final a in extracted)
              if (_cdnUri(a.url) && a.mimeType.startsWith('audio/'))
                (
                  url: a.url,
                  mime: a.mimeType,
                  bitrate: a.bitrate,
                  dubbed: false,
                  loudness: null,
                ),
          ]..sort((a, b) => _score(b, quality).compareTo(_score(a, quality)));
          for (final candidate in candidates) {
            final headers = profiles.InnerTubeClients.cdnHeaders(candidate.url);
            final probe = await _probe(candidate.url, headers);
            if (_forbidden(probe)) {
              _block(id, extractorName);
              break;
            }
            if (probe != 200 && probe != 206) continue;
            final lease = await _accept(
              id,
              key,
              epoch,
              candidate,
              extractorName,
              headers,
              quality,
            );
            if (lease != null) return Result.success(lease);
          }
        } on Exception catch (error) {
          lastFailure ??= requestFailure(error);
        }
      }
      return Result.failure(
        lastFailure ?? const UnavailableFailure('No playable audio stream.'),
      );
    } on Exception catch (error) {
      return Result.failure(requestFailure(error));
    }
  }

  bool _cdnUri(Uri uri) =>
      uri.scheme == 'https' &&
      (uri.host == 'googlevideo.com' || uri.host.endsWith('.googlevideo.com'));

  Map<String, String> _headers(Uri uri, profiles.InnerTubeClient client) {
    // Header selection is based only on the winning request profile. The URI
    // used for inference isn't sent to the CDN or written into the lease.
    return profiles.InnerTubeClients.cdnHeaders(
      uri.replace(queryParameters: {'c': client.name, 'cver': client.version}),
    );
  }

  int _score(_Candidate c, AudioQuality quality) {
    final source = c.dubbed ? 0 : 10000000;
    final opus = c.mime.contains('opus') || c.mime.startsWith('audio/webm');
    return source +
        (switch (quality) {
          AudioQuality.low => (c.bitrate <= 96000 ? 1000000 : 0) - c.bitrate,
          AudioQuality.medium => 1000000 - (c.bitrate - 128000).abs(),
          AudioQuality.high ||
          AudioQuality.auto => (opus ? 1000000 : 0) + c.bitrate,
        });
  }

  Future<int?> _probe(Uri uri, Map<String, String> headers) async {
    final reply = await _cdn.getUri<ResponseBody>(
      uri,
      options: Options(
        headers: {...headers, 'Range': 'bytes=0-16383'},
        responseType: ResponseType.stream,
        followRedirects: false,
        validateStatus: (_) => true,
      ),
    );
    await reply.data?.stream.listen(null).cancel();
    final status = reply.statusCode;
    final mime = reply.headers.value('content-type')?.toLowerCase();
    if (status == 200 || status == 206) {
      return mime?.startsWith('audio/') == true ? status : null;
    }
    return status;
  }

  Future<StreamLease?> _accept(
    String id,
    String key,
    int epoch,
    _Candidate c,
    String client,
    Map<String, String> headers,
    AudioQuality quality,
  ) async {
    final now = _now();
    final expiry = int.tryParse(c.url.queryParameters['expire'] ?? '');
    final limit = now.add(const Duration(minutes: 20)).millisecondsSinceEpoch;
    final expiresAt = DateTime.fromMillisecondsSinceEpoch(
      min(limit, expiry == null ? limit : expiry * 1000),
      isUtc: true,
    );
    if (!expiresAt.isAfter(now)) return null;
    if ((_epochs[id] ?? 0) != epoch) throw const ExpiredLeaseFailure();
    await _db.saveStreamCache(
      StreamCacheEntry(
        cacheKey: key,
        videoId: id,
        url: c.url,
        clientName: client,
        expiresAt: expiresAt,
        fetchedAt: now,
        headers: headers,
        bitrate: c.bitrate,
        mimeType: c.mime,
        loudnessDb: c.loudness,
      ),
    );
    return StreamLease(
      url: c.url,
      clientName: client,
      qualityLabel: _label(c.bitrate, quality),
      expiresAt: expiresAt,
      headers: headers,
      bitrate: c.bitrate,
      mimeType: c.mime,
      loudnessDb: c.loudness,
    );
  }

  /// Native playback errors can hide the HTTP status behind "Source error".
  /// Check the same lease with its original CDN headers before failing over.
  Future<bool> isRejected(StreamLease lease) async {
    if (lease.isLocal || !_cdnUri(lease.url)) return false;
    try {
      return _forbidden(await _probe(lease.url, lease.headers));
    } on DioException catch (error) {
      return _forbidden(error.response?.statusCode);
    }
  }

  bool _forbidden(int? status) => status == 403 || status == 410;
  bool _blocked(String id, String client) =>
      _cooldown[(id, client)]?.isAfter(_now()) == true;
  void _block(String id, String client) =>
      _cooldown[(id, client)] = _now().add(const Duration(minutes: 10));

  Future<void> invalidateLease(String videoId, [String? failedClient]) async {
    if (failedClient != null) _block(videoId, failedClient);
    _epochs[videoId] = (_epochs[videoId] ?? 0) + 1;
    for (final quality in AudioQuality.values) {
      _inFlight.remove((videoId, quality));
    }
    await Future.wait(
      AudioQuality.values.map(
        (quality) => _db.removeStreamCache(_key(videoId, quality)),
      ),
    );
  }

  static Future<List<ExtractedAudio>> _extractAudio(String id) async {
    final client = yt.YoutubeExplode();
    try {
      final manifest = await client.videos.streamsClient.getManifest(id);
      return [
        for (final stream in manifest.audioOnly)
          (
            url: stream.url,
            mimeType: stream.container.name == 'webm'
                ? 'audio/webm'
                : 'audio/mp4',
            bitrate: stream.bitrate.bitsPerSecond,
          ),
      ];
    } finally {
      client.close();
    }
  }
}
