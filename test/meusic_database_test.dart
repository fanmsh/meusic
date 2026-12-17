import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meusic/data/db/meusic_database.dart';
import 'package:meusic/data/models/lyrics_models.dart';
import 'package:meusic/data/models/playlist_models.dart';
import 'package:meusic/data/models/queue_models.dart';
import 'package:meusic/data/models/track.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final now = DateTime.utc(2026, 12, 10);
  final song = Track(
    id: 'song',
    source: TrackSource.ytMusic,
    title: 'Song',
    artists: const [ArtistRef(id: 'artist', name: 'Artist')],
  );
  final older = Track(id: 'older', source: TrackSource.local, title: 'Older');
  late Directory directory;
  late DatabaseFactory factory;
  late MeusicDatabase db;
  late String dbPath;

  setUp(() async {
    factory = databaseFactoryFfi;
    directory = await Directory.systemTemp.createTemp('meusic-test-');
    dbPath = p.join(directory.path, MeusicDatabase.filename);
    db = await MeusicDatabase.open(path: dbPath, factory: factory);
  });

  tearDown(() async {
    await db.close();
    await directory.delete(recursive: true);
  });

  test(
    'queue playlists save atomically and entries reorder by occurrence',
    () async {
      final list = UserPlaylist(
        id: 'saved',
        name: 'Saved Queue',
        createdAt: now,
        updatedAt: now,
      );
      PlaylistEntry entry(String id, Track track, int position) =>
          PlaylistEntry(
            entryId: id,
            playlistId: list.id,
            track: track,
            position: position,
            addedAt: now,
          );
      await expectLater(
        db.savePlaylistWithEntries(list, [
          entry('same', song, 0),
          entry('same', older, 1),
        ]),
        throwsA(isA<DatabaseException>()),
      );
      expect(await db.getPlaylist(list.id), isNull);

      await db.savePlaylistWithEntries(list, [
        entry('one', song, 0),
        entry('two', song, 1),
      ]);
      await db.appendPlaylistTrack(list.id, older, entryId: 'three', now: now);
      await db.reorderPlaylistEntries(list.id, ['three', 'two', 'one']);
      await expectLater(
        db.reorderPlaylistEntries(list.id, ['three', 'three', 'one']),
        throwsArgumentError,
      );
      expect(
        (await db.getPlaylistEntries(list.id)).map((entry) => entry.entryId),
        ['three', 'two', 'one'],
      );
    },
  );

  test(
    'uses WAL and foreign keys and preserves playlist entries on updates',
    () async {
      final connection = await factory.openDatabase(dbPath);
      expect(
        (await connection.rawQuery('PRAGMA journal_mode')).single.values.single,
        'wal',
      );
      expect(
        (await connection.rawQuery('PRAGMA foreign_keys')).single.values.single,
        1,
      );
      expect(
        (await connection.rawQuery('PRAGMA busy_timeout')).single.values.single,
        5000,
      );
      expect(
        (await connection.rawQuery('PRAGMA synchronous')).single.values.single,
        1,
      );
      UserPlaylist playlist(String name) =>
          UserPlaylist(id: 'p', name: name, createdAt: now, updatedAt: now);
      await db.savePlaylist(playlist('Playlist'));
      await db.setFavorite(song, addedAt: now);
      for (var i = 0; i < 2; i++) {
        await db.savePlaylistEntry(
          PlaylistEntry(
            entryId: 'e$i',
            playlistId: 'p',
            track: song,
            position: i,
            addedAt: now,
          ),
        );
      }
      await db.savePlaylist(playlist('Renamed'));
      await db.upsertTrack(song.copyWith(title: 'Updated'));
      expect((await db.getPlaylist('p'))?.name, 'Renamed');
      expect((await db.getFavorites()).single.track.title, 'Updated');
      expect((await db.getPlaylistEntries('p')).map((e) => e.entryId), [
        'e0',
        'e1',
      ]);
      await db.deletePlaylist('p');
      expect(await db.getPlaylistEntries('p'), isEmpty);
      expect(await db.isFavorite(song.id), isTrue);
    },
  );

  test('position checkpoints only update the existing snapshot row', () async {
    await db.saveQueuePosition(700);
    expect(await db.loadQueueSnapshot(), isNull);

    final state = QueueState(
      entries: [
        QueueEntry(track: song, lane: QueueLane.history),
        QueueEntry(track: older, lane: QueueLane.user),
      ],
      currentIndex: 1,
      revision: 7,
    );
    await db.saveQueueSnapshot(state, positionMs: 1400);
    final connection = await factory.openDatabase(dbPath);
    final entries = await connection.query(
      'queue_entries',
      orderBy: 'position',
    );
    // A delete/reinsert could yield identical rows, so reject writes outright.
    for (final operation in ['INSERT', 'UPDATE', 'DELETE']) {
      await connection.execute('''
        CREATE TRIGGER forbid_queue_$operation BEFORE $operation ON queue_entries
        BEGIN SELECT RAISE(ABORT, 'Queue entries must not change'); END
      ''');
    }
    await connection.update('queue_snapshot', {
      'updated_at': 0,
    }, where: 'id = 1');
    final before = (await connection.query('queue_snapshot')).single;

    await db.saveQueuePosition(2800);
    final after = (await connection.query('queue_snapshot')).single;
    expect(after['updated_at'], greaterThan(0));
    expect(after, {
      ...before,
      'position_ms': 2800,
      'updated_at': after['updated_at'],
    });
    expect(
      await connection.query('queue_entries', orderBy: 'position'),
      entries,
    );
    expect((await db.loadQueueSnapshot())!.positionMs, 2800);

    await db.saveQueuePosition(-1);
    expect((await db.loadQueueSnapshot())!.positionMs, 0);
  });

  test(
    'queue round-trips occurrence IDs and rolls back a bad snapshot',
    () async {
      final first = QueueEntry(track: song, lane: QueueLane.history);
      final second = QueueEntry(track: song, lane: QueueLane.user);
      final state = QueueState(
        entries: [first, second],
        currentIndex: 1,
        repeatMode: RepeatMode.all,
        shuffleEnabled: true,
        autoplayEnabled: false,
        originalOrderIds: [second.entryId, first.entryId],
        revision: 4,
      );
      await db.saveQueueSnapshot(state, positionMs: 1400);
      await expectLater(
        db.saveQueueSnapshot(
          state.copyWith(entries: [first, first]),
          positionMs: 7,
        ),
        throwsA(isA<DatabaseException>()),
      );
      await db.close();
      db = await MeusicDatabase.open(path: dbPath, factory: factory);
      final saved = (await db.loadQueueSnapshot())!;
      expect(saved.state.entries.map((e) => e.entryId), [
        first.entryId,
        second.entryId,
      ]);
      expect(saved.state.currentEntry?.entryId, second.entryId);
      expect(saved.state.originalOrderIds, state.originalOrderIds);
      expect(saved.state.repeatMode, RepeatMode.all);
      expect(saved.state.shuffleEnabled, isTrue);
      expect(saved.state.autoplayEnabled, isFalse);
      expect(saved.state.revision, 4);
      expect(saved.positionMs, 1400);
      await db.clearQueueSnapshot();
      expect(await db.loadQueueSnapshot(), isNull);
    },
  );

  test(
    'typed caches enforce expiry and round-trip lyrics and preferences',
    () async {
      final lease = StreamCacheEntry(
        cacheKey: 'lease',
        videoId: 'song',
        clientName: 'WEB_REMIX',
        url: Uri.parse('https://example.com/stream'),
        fetchedAt: now,
        expiresAt: now.add(const Duration(seconds: 1)),
        headers: {'User-Agent': 'agent'},
      );
      final doc = LyricsDocument(
        trackId: song.id,
        provider: LyricsProviderId.local,
        granularity: LyricsGranularity.word,
        lines: [
          LyricLine(
            id: 'line',
            text: 'Hello',
            words: const [
              LyricWord(
                startMs: 1,
                endMs: 350,
                text: 'Hello',
                isBackground: true,
              ),
            ],
          ),
        ],
      );
      await db.saveStreamCache(lease);
      await db.saveLyricsCache(
        LyricsCacheEntry(cacheKey: 'lyrics', document: doc, fetchedAt: now),
      );
      await db.saveLyricsPreference(
        LyricsPreference(
          trackId: song.id,
          preferredProvider: LyricsProviderId.local,
          offsetMs: -250,
        ),
      );
      expect(
        (await db.getStreamCache('lease', now: now))?.headers,
        lease.headers,
      );
      expect(await db.getStreamCache('lease', now: lease.expiresAt), isNull);
      await db.pruneExpiredCaches(now: lease.expiresAt);
      expect(await db.getStreamCache('lease', now: now), isNull);
      expect(
        (await db.getLyricsCache('lyrics', now: now))?.document.toJson(),
        doc.toJson(),
      );
      expect((await db.getLyricsPreference(song.id))?.offsetMs, -250);
    },
  );

  test(
    'download and search CRUD plus recent, repeat and rediscover stats',
    () async {
      await db.saveDownload(
        DownloadRecord(
          track: song,
          status: DownloadStatus.completed,
          createdAt: now,
          progress: 1,
          bytesDownloaded: 300,
          totalBytes: 300,
        ),
      );
      expect(
        (await db.getDownloads(status: DownloadStatus.completed))
            .single
            .bytesDownloaded,
        300,
      );
      await db.removeDownload(song.id);
      expect(await db.getDownload(song.id), isNull);
      await db.saveSearch('  song ', searchedAt: now);
      await db.saveSearch(
        'song',
        searchedAt: now.add(const Duration(seconds: 5)),
      );
      expect((await db.getSearchHistory()).single.query, 'song');
      await db.removeSearch('song');
      expect(await db.getSearchHistory(), isEmpty);

      Future<void> record(String id, Track track, int days, int heardMs) =>
          db.saveListenEvent(
            ListenEvent(
              id: id,
              track: track,
              startedAt: now.subtract(Duration(days: days)),
              heardMs: heardMs,
            ),
          );
      await record('play', song, 1, 10000);
      await record('play', song.copyWith(title: 'Latest'), 1, 60000);
      await record('previous', song, 2, 40000);
      await record('old', older, 60, 50000);
      expect((await db.getRecentHistory()).map((e) => e.id), [
        'play',
        'previous',
        'old',
      ]);
      expect((await db.getOnRepeatTracks(now: now)).single.title, 'Latest');
      expect((await db.getRediscoverTracks(now: now)).single, older);
      expect((await db.getTopArtists()).single.heardMs, 100000);
      expect((await db.getListeningStats()).listenCount, 3);
    },
  );
}
