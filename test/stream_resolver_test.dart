import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meusic/core/utils/result.dart';
import 'package:meusic/data/db/meusic_database.dart';
import 'package:meusic/data/innertube/innertube_client.dart';

import 'package:meusic/data/models/playlist_models.dart';
import 'package:meusic/data/models/settings_models.dart';
import 'package:meusic/data/models/track.dart';
import 'package:meusic/data/streaming/stream_resolver.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final now = DateTime.utc(2026, 12, 10);
  final track = Track(
    id: 'aTrackId001',
    title: 'Fixture',
    source: TrackSource.ytMusic,
  );
  late MeusicDatabase db;
  late Dio api, cdn;
  late InnerTubeClient client;
  late List<String> attempts;
  late List<RequestOptions> probes;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'innertube.visitorData': 'anonymous-test-token',
    });
    db = await MeusicDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    api = Dio();
    cdn = Dio();
    client = InnerTubeClient(api, await SharedPreferences.getInstance());
    attempts = [];
    probes = [];
  });

  tearDown(() async {
    api.close(force: true);
    cdn.close(force: true);
    await db.close();
  });

  String url(String path, [int minutes = 60]) =>
      'https://fixture.googlevideo.com/$path?expire=${now.add(Duration(minutes: minutes)).millisecondsSinceEpoch ~/ 1000}';

  JsonMap candidate(
    String path,
    int bitrate,
    String mime, {
    bool dub = false,
    int minutes = 60,
  }) => {
    'url': url(path, minutes),
    'mimeType': mime,
    'bitrate': bitrate,
    'audioTrack': {'audioIsOriginal': !dub},
  };

  void apiReply(
    JsonMap Function(String) reply, {
    int Function(String)? status,
  }) {
    api.interceptors.add(
      InterceptorsWrapper(
        onRequest: (opts, handler) {
          final name = opts.headers['X-YouTube-Client-Name'];
          final version = opts.headers['X-YouTube-Client-Version'];
          final key = '$name/$version';
          attempts.add(key);
          final code = status?.call(key) ?? 200;
          if (code != 200) {
            handler.reject(
              DioException.badResponse(
                statusCode: code,
                requestOptions: opts,
                response: Response<Object?>(
                  requestOptions: opts,
                  statusCode: code,
                ),
              ),
            );
            return;
          }
          handler.resolve(
            Response<Object?>(
              requestOptions: opts,
              data: reply(key),
              statusCode: 200,
            ),
          );
        },
      ),
    );
  }

  void cdnReply(({int code, String mime}) Function(Uri) reply) {
    cdn.interceptors.add(
      InterceptorsWrapper(
        onRequest: (opts, handler) {
          probes.add(opts);
          final res = reply(opts.uri);
          handler.resolve(
            Response<ResponseBody>(
              requestOptions: opts,
              statusCode: res.code,
              headers: Headers.fromMap({
                'content-type': [res.mime],
              }),
              data: ResponseBody(Stream<Uint8List>.empty(), res.code),
            ),
          );
        },
      ),
    );
  }

  test('single flight, original audio scoring, restricted headers, expiry and cooldown', () async {
    apiReply(
      (_) => {
        'streamingData': {
          'adaptiveFormats': [
            candidate('dub', 256000, 'audio/webm', dub: true),
            candidate('aac', 170000, 'audio/mp4'),
            candidate('opus', 128000, 'audio/webm', minutes: 12),
          ],
        },
        'playerConfig': {
          'audioConfig': {'loudnessDb': 4.25},
        },
      },
    );
    cdnReply(
      (_) => attempts.last.startsWith('101/')
          ? (code: 403, mime: 'text/html')
          : (code: 206, mime: 'audio/webm'),
    );
    final resolver = StreamResolver(
      client,
      db,
      cdn,
      now: () => now,
      extract: (_) async => throw StateError('Unexpected extractor call'),
    );
    final first = resolver.resolve(track);
    expect(resolver.resolve(track), same(first));
    final lease = (await first as Success<StreamLease>).value;
    expect(attempts, ['101/0.1', '101/1.02', '28/1.43.32']);
    expect(lease.clientName, 'ANDROID_VR/1.43.32');
    expect(lease.url.path, '/opus');
    expect(lease.headers.keys, ['User-Agent']);
    expect(lease.headers['User-Agent'], contains('1.43.32'));
    expect(probes.last.headers['Range'], 'bytes=0-16383');
    expect(probes.last.headers.containsKey('X-Goog-Visitor-Id'), isFalse);
    expect(lease.expiresAt, now.add(const Duration(minutes: 12)));
    expect(lease.loudnessDb, 4.25);
    expect(
      (await resolver.resolve(track) as Success<StreamLease>).value.url,
      lease.url,
    );
    expect(attempts, hasLength(3));
    await resolver.invalidateLease(track.id, lease.clientName);
    expect(
      (await resolver.resolve(track) as Success<StreamLease>).value.clientName,
      'ANDROID_VR/1.65.10',
    );
    expect(attempts, [
      '101/0.1',
      '101/1.02',
      '28/1.43.32',
      '101/0.1',
      '28/1.65.10',
    ]);
  });

  for (final (name, primaryHttp, playability, cdnStatus, expected) in [
    ('400 precondition refusal', 400, 'OK', 206, '101/1.02'),
    ('429 rate limit', 429, 'OK', 206, '28/1.43.32'),
    ('503 server error', 503, 'OK', 206, '28/1.43.32'),
    ('working primary', 200, 'OK', 206, '101/0.1'),
    ('playability refusal', 200, 'UNPLAYABLE', 206, '101/1.02'),
    ('all CDN candidates forbidden', 200, 'OK', 403, '101/1.02'),
    ('CDN rate limit', 200, 'OK', 429, '28/1.43.32'),
  ]) {
    test('VISIONOS fallback on $name', () async {
      apiReply(
        (key) => {
          'playabilityStatus': {
            'status': key == '101/0.1' ? playability : 'OK',
          },
          'streamingData': {
            'adaptiveFormats': [candidate('audio', 128000, 'audio/webm')],
          },
        },
        status: (key) => key == '101/0.1' ? primaryHttp : 200,
      );
      cdnReply(
        (_) => attempts.last == '101/0.1' && cdnStatus != 206
            ? (code: cdnStatus, mime: 'text/html')
            : (code: 206, mime: 'audio/webm'),
      );
      final resolver = StreamResolver(client, db, cdn, now: () => now);
      final lease =
          (await resolver.resolve(track) as Success<StreamLease>).value;
      expect(attempts, ['101/0.1', if (expected != '101/0.1') expected]);
      if (expected == '101/1.02') {
        expect(lease.clientName, 'VISIONOS/1.02');
        expect(lease.headers['User-Agent'], contains('RealityDevice17,1'));
      }
    });
  }

  test(
    'VISIONOS tries another primary candidate after a single CDN refusal',
    () async {
      apiReply(
        (_) => {
          'streamingData': {
            'adaptiveFormats': [
              candidate('refused', 128000, 'audio/webm'),
              candidate('working', 96000, 'audio/webm'),
            ],
          },
        },
      );
      cdnReply(
        (uri) => uri.path == '/refused'
            ? (code: 403, mime: 'text/html')
            : (code: 206, mime: 'audio/webm'),
      );
      final resolver = StreamResolver(client, db, cdn, now: () => now);
      final lease =
          (await resolver.resolve(track) as Success<StreamLease>).value;
      expect(attempts, ['101/0.1']);
      expect(lease.url.path, '/working');
    },
  );

  test('cipher-only clients fall back to extractor and low favors smallest eligible audio', () async {
    apiReply(
      (_) => {
        'streamingData': {
          'adaptiveFormats': [
            {
              'signatureCipher': 'mock',
              'mimeType': 'audio/mp4',
              'bitrate': 120000,
            },
          ],
        },
      },
    );
    cdnReply((_) => (code: 206, mime: 'audio/mp4'));
    final resolver = StreamResolver(
      client,
      db,
      cdn,
      now: () => now,
      extract: (_) async => [
        (url: Uri.parse(url('96')), mimeType: 'audio/mp4', bitrate: 96000),
        (url: Uri.parse(url('64')), mimeType: 'audio/mp4', bitrate: 64000),
        (url: Uri.parse(url('128')), mimeType: 'audio/webm', bitrate: 128000),
      ],
    );
    final lease = (await resolver.resolve(
      track,
      quality: AudioQuality.low,
    ) as Success<StreamLease>).value;
    expect(attempts, hasLength(7));
    expect(lease.url.path, '/64');
    expect(lease.clientName, StreamResolver.extractorName);
    expect(lease.expiresAt, now.add(const Duration(minutes: 20)));
  });

  test(
    'local content URI and completed file bypass all network calls',
    () async {
      final resolver = StreamResolver(client, db, cdn, now: () => now);
      final local = track.copyWith(
        id: 'LOCAL:42',
        source: TrackSource.local,
        localUri: 'content://media/external/audio/media/42',
      );
      final resolved =
          (await resolver.resolve(local) as Success<StreamLease>).value;
      expect(resolved.url.scheme, 'content');
      expect(resolved.isLocal, isTrue);
      final directory = await Directory.systemTemp.createTemp(
        'meusic-offline-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = await File.fromUri(directory.uri.resolve('song.m4a'))
          .writeAsBytes([1, 2, 3]);
      await db.saveDownload(
        DownloadRecord(
          track: track,
          status: DownloadStatus.completed,
          createdAt: now,
          filePath: file.path,
        ),
      );
      final download =
          (await resolver.resolve(track) as Success<StreamLease>).value;
      expect(download.isOfflineDownload, isTrue);
      expect(download.url, file.uri);
      expect(attempts, isEmpty);
      expect(probes, isEmpty);
    },
  );
}
