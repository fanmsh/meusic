import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meusic/core/utils/result.dart';
import 'package:meusic/data/db/meusic_database.dart';
import 'package:meusic/data/innertube/innertube_client.dart';
import 'package:meusic/data/lyrics/lyrics_providers.dart';
import 'package:meusic/data/lyrics/lyrics_repository.dart';
import 'package:meusic/data/models/lyrics_models.dart';
import 'package:meusic/data/models/track.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FixtureLyrics implements LyricsProvider {
  FixtureLyrics(this.id, this.level, {this.gate});
  @override
  final LyricsProviderId id;
  LyricsGranularity level;
  Completer<void>? gate;
  int calls = 0;

  @override
  Future<LyricsDocument> fetch(Track track, {CancelToken? cancelToken}) async {
    calls++;
    if (gate != null) await gate!.future;
    return LyricsDocument(trackId: track.id, provider: id, granularity: level);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late MeusicDatabase db;
  late DateTime now;
  final track = Track(
    id: 'aTrackId001',
    title: 'Fixture',
    source: TrackSource.ytMusic,
  );

  setUp(() async {
    db = await MeusicDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    now = DateTime.utc(2026, 12, 10);
  });
  tearDown(() async => db.close());

  test('deduplicates, prefers word timing, retains override and offset, and expires positives after seven days', () async {
    final line = FixtureLyrics(LyricsProviderId.lrclib, LyricsGranularity.line);
    final words = FixtureLyrics(
      LyricsProviderId.lyricsPlus,
      LyricsGranularity.word,
    );
    final repo = LyricsRepository(db, [line, words], now: () => now);
    final first = repo.fetch(track);
    expect(repo.fetch(track), same(first));
    expect(
      (await first as Success<LyricsSelection>).value.document.provider,
      words.id,
    );
    await repo.saveOffset(track.id, -185);
    final explicit = (await repo.fetchFromProvider(
      track,
      line.id,
    ) as Success<LyricsSelection>).value;
    expect((explicit.document.provider, explicit.offsetMs), (line.id, -185));
    expect(
      (await repo.fetch(
        track,
      ) as Success<LyricsSelection>).value.document.provider,
      line.id,
    );
    expect((line.calls, words.calls), (1, 1));
    now = now.add(const Duration(days: 7, seconds: 1));
    await repo.fetch(track);
    expect((line.calls, words.calls), (2, 2));
  });

  test('negative cache expires after 24 hours', () async {
    final missing = FixtureLyrics(
      LyricsProviderId.unison,
      LyricsGranularity.none,
    );
    final repo = LyricsRepository(db, [missing], now: () => now);
    await repo.fetch(track);
    await repo.fetch(track);
    expect(missing.calls, 1);
    now = now.add(const Duration(hours: 24, seconds: 1));
    await repo.fetch(track);
    expect(missing.calls, 2);
  });

  test(
    'superseded provider response does not persist a stale document',
    () async {
      final gate = Completer<void>();
      final slow = FixtureLyrics(
        LyricsProviderId.lyricsPlus,
        LyricsGranularity.word,
        gate: gate,
      );
      final fast = FixtureLyrics(
        LyricsProviderId.unison,
        LyricsGranularity.plain,
      );
      final repo = LyricsRepository(db, [slow, fast], now: () => now);
      final pending = repo.fetch(track);
      final pick = await repo.fetchFromProvider(track, fast.id);
      gate.complete();
      expect(
        (pick as Success<LyricsSelection>).value.document.provider,
        fast.id,
      );
      expect(await pending, isA<Failure<LyricsSelection>>());
      final row = await db.getLyricsCache('aTrackId001:lyricsPlus', now: now);
      expect(row, isNull);
    },
  );

  test('YouTube mobile lyrics unwrap nested timed data without catalog visitor headers', () async {
    SharedPreferences.setMockInitialValues({
      'innertube.visitorData': 'test-visitor',
    });
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    final requests = <RequestOptions>[];
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          requests.add(request);
          final response = request.uri.path.endsWith('/next')
              ? {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'endpoint': {
                          'browseEndpoint': {'browseId': 'MPLYlyrics'},
                        },
                      },
                    },
                  ],
                }
              : {
                  'contents': {
                    'timedLyricsModel': {
                      'lyricsData': {
                        'timedLyricsData': [
                          {
                            'lyricLine': 'Fixture line',
                            'cueRange': {
                              'startTimeMilliseconds': '1250',
                              'endTimeMilliseconds': '2470',
                            },
                          },
                        ],
                      },
                    },
                  },
                };
          handler.resolve(
            Response<Object?>(
              requestOptions: request,
              data: response,
              statusCode: 200,
            ),
          );
        },
      ),
    );
    final client = InnerTubeClient(dio, await SharedPreferences.getInstance());
    final result = await YouTubeMusicLyricsProvider(client).fetch(track);
    expect(result.granularity, LyricsGranularity.line);
    expect(result.lines.single.startMs, 1250);
    expect(result.lines.single.endMs, 2470);
    expect(requests.last.headers['X-YouTube-Client-Name'], '21');
    expect(requests.last.headers['X-Goog-Visitor-Id'], isNull);
  });
}
