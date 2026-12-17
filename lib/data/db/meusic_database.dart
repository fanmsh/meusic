import 'dart:async';
import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/lyrics_models.dart';
import '../models/playlist_models.dart';
import '../models/queue_models.dart';
import '../models/track.dart';

typedef QueueCheckpoint = ({QueueState state, int positionMs});

class FavoriteRecord {
  const FavoriteRecord(this.track, this.addedAt);
  final Track track;
  final DateTime addedAt;
}

typedef PlaylistBackup = ({UserPlaylist playlist, List<PlaylistEntry> entries});

typedef LibraryBackup = ({
  List<FavoriteRecord> favorites,
  List<PlaylistBackup> playlists,
  List<ListenEvent> listeningHistory,
});

class StreamCacheEntry {
  StreamCacheEntry({
    required this.cacheKey,
    required this.videoId,
    required this.url,
    required this.clientName,
    required this.fetchedAt,
    required this.expiresAt,
    Map<String, String> headers = const {},
    this.mimeType,
    this.bitrate,
    this.loudnessDb,
  }) : headers = Map.unmodifiable(headers);
  final String cacheKey, videoId, clientName;
  final Uri url;
  final Map<String, String> headers;
  final String? mimeType;
  final int? bitrate;
  final double? loudnessDb;
  final DateTime fetchedAt, expiresAt;
}

class LyricsCacheEntry {
  const LyricsCacheEntry({
    required this.cacheKey,
    required this.document,
    required this.fetchedAt,
    this.expiresAt,
  });
  final String cacheKey;
  final LyricsDocument document;
  final DateTime fetchedAt;
  final DateTime? expiresAt;
}

class LyricsPreference {
  const LyricsPreference({
    required this.trackId,
    this.preferredProvider,
    this.offsetMs = 0,
  });
  final String trackId;
  final LyricsProviderId? preferredProvider;
  final int offsetMs;
}

class SearchHistoryEntry {
  const SearchHistoryEntry(this.query, this.searchedAt);
  final String query;
  final DateTime searchedAt;
}

class MeusicDatabase {
  MeusicDatabase._(this._db);
  final Database _db;
  static const filename = 'meusic_v1.db';

  static Future<MeusicDatabase> open({
    String? path,
    DatabaseFactory? factory,
  }) async {
    final backend = factory ?? databaseFactory;
    final db = await backend.openDatabase(
      path ?? p.join(await backend.getDatabasesPath(), filename),
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (db) async {
          await db.rawQuery('PRAGMA journal_mode = WAL');
          await db.rawQuery('PRAGMA busy_timeout = 5000');
          await db.rawQuery('PRAGMA synchronous = NORMAL');
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: (db, _) async {
          final batch = db.batch();
          for (final statement in _schema) {
            batch.execute(statement);
          }
          await batch.commit(noResult: true);
        },
      ),
    );
    return MeusicDatabase._(db);
  }

  final _historyUpdates = StreamController<void>.broadcast();
  Stream<void> get historyUpdates => _historyUpdates.stream;

  Future<void> close() async {
    await _db.close();
    await _historyUpdates.close();
  }

  Future<void> upsertTrack(Track track, {DateTime? updatedAt}) =>
      _db.transaction(
        (txn) => _writeTrack(txn, track, updatedAt ?? DateTime.now()),
      );

  Future<Track?> getTrack(String id) async =>
      _first(await _byKey('tracks', 'id', id), _track);

  Future<List<Track>> getTracks({TrackSource? source}) async =>
      (await _db.query(
        'tracks',
        where: source == null ? null : 'source = ?',
        whereArgs: source == null ? null : [source.name],
        orderBy: 'title COLLATE NOCASE, id',
      )).map(_track).toList();

  Future<void> deleteTrack(String id) => _delete('tracks', 'id', id);

  Future<void> setFavorite(Track track, {DateTime? addedAt}) async {
    final now = addedAt ?? DateTime.now();
    await _db.transaction((txn) async {
      await _writeTrack(txn, track, now);
      await txn.insert('favorites', {
        'track_id': track.id,
        'added_at': _ms(now),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    });
  }

  Future<bool> isFavorite(String trackId) async =>
      (await _byKey('favorites', 'track_id', trackId)).isNotEmpty;

  Future<List<FavoriteRecord>> getFavorites() => _readFavorites(_db);

  static Future<List<FavoriteRecord>> _readFavorites(
    DatabaseExecutor db,
  ) async =>
      (await db.rawQuery('''
    SELECT t.*, f.added_at FROM favorites f JOIN tracks t ON t.id = f.track_id
    ORDER BY f.added_at DESC, t.id
  '''))
          .map((row) => FavoriteRecord(_track(row), _date(row, 'added_at')))
          .toList();

  Future<void> removeFavorite(String trackId) =>
      _delete('favorites', 'track_id', trackId);

  Future<void> savePlaylist(UserPlaylist playlist) async {
    // REPLACE would delete the existing playlist and cascade to its entries.
    await _db.transaction((txn) async {
      final values = <String, Object?>{
        'name': playlist.name,
        'description': playlist.description,
        'artwork_path': playlist.artworkPath,
        'updated_at': _ms(playlist.updatedAt),
      };
      final updated = await txn.update(
        'user_playlists',
        values,
        where: 'id = ?',
        whereArgs: [playlist.id],
      );
      if (updated == 0) {
        await txn.insert('user_playlists', {
          'id': playlist.id,
          'created_at': _ms(playlist.createdAt),
          ...values,
        });
      }
    });
  }

  Future<UserPlaylist?> getPlaylist(String id) async =>
      _first(await _byKey('user_playlists', 'id', id), _playlist);

  Future<List<UserPlaylist>> getPlaylists() => _readPlaylists(_db);

  static Future<List<UserPlaylist>> _readPlaylists(DatabaseExecutor db) async =>
      (await db.query(
        'user_playlists',
        orderBy: 'updated_at DESC, id',
      )).map(_playlist).toList();

  Future<void> deletePlaylist(String id) => _delete('user_playlists', 'id', id);

  Future<void> savePlaylistEntry(PlaylistEntry entry) async {
    await _db.transaction((txn) async {
      await _writeTrack(txn, entry.track, DateTime.now());
      await _upsert(txn, 'playlist_entries', {
        'entry_id': entry.entryId,
        'playlist_id': entry.playlistId,
        'track_id': entry.track.id,
        'position': entry.position,
        'added_at': _ms(entry.addedAt),
      });
    });
  }

  Future<PlaylistEntry?> getPlaylistEntry(String entryId) async => _first(
    await _db.rawQuery(
      '''
        SELECT e.*, t.* FROM playlist_entries e JOIN tracks t ON t.id = e.track_id
        WHERE e.entry_id = ?
      ''',
      [entryId],
    ),
    _playlistEntry,
  );

  Future<List<PlaylistEntry>> getPlaylistEntries(String playlistId) =>
      _readPlaylistEntries(_db, playlistId);

  static Future<List<PlaylistEntry>> _readPlaylistEntries(
    DatabaseExecutor db,
    String playlistId,
  ) async => (await db.rawQuery(
    '''
        SELECT e.*, t.* FROM playlist_entries e JOIN tracks t ON t.id = e.track_id
        WHERE e.playlist_id = ? ORDER BY e.position, e.entry_id
      ''',
    [playlistId],
  )).map(_playlistEntry).toList();

  Future<void> removePlaylistEntry(String entryId) =>
      _delete('playlist_entries', 'entry_id', entryId);

  Future<void> appendPlaylistTrack(
    String playlistId,
    Track track, {
    required String entryId,
    required DateTime now,
  }) => _db.transaction((txn) async {
    final rows = await txn.rawQuery(
      'SELECT COALESCE(MAX(position) + 1, 0) AS next FROM playlist_entries WHERE playlist_id = ?',
      [playlistId],
    );
    await _writeTrack(txn, track, now);
    await txn.insert('playlist_entries', {
      'entry_id': entryId,
      'playlist_id': playlistId,
      'track_id': track.id,
      'position': rows.single['next'],
      'added_at': _ms(now),
    });
    await txn.update(
      'user_playlists',
      {'updated_at': _ms(now)},
      where: 'id = ?',
      whereArgs: [playlistId],
    );
  });

  Future<void> reorderPlaylistEntries(
    String playlistId,
    List<String> orderedEntryIds,
  ) => _db.transaction((txn) async {
    final rows = await txn.query(
      'playlist_entries',
      columns: ['entry_id'],
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
    );
    final ids = rows.map((row) => row['entry_id']).toSet();
    if (orderedEntryIds.length != ids.length ||
        !orderedEntryIds.every(ids.remove)) {
      throw ArgumentError('The order must contain every entry exactly once.');
    }
    final batch = txn.batch();
    for (final (index, entryId) in orderedEntryIds.indexed) {
      batch.update(
        'playlist_entries',
        {'position': index},
        where: 'entry_id = ? AND playlist_id = ?',
        whereArgs: [entryId, playlistId],
      );
    }
    batch.update(
      'user_playlists',
      {'updated_at': _ms(DateTime.now())},
      where: 'id = ?',
      whereArgs: [playlistId],
    );
    await batch.commit(noResult: true);
  });

  Future<void> savePlaylistWithEntries(
    UserPlaylist playlist,
    List<PlaylistEntry> entries,
  ) => _db.transaction((txn) async {
    await txn.insert('user_playlists', {
      'id': playlist.id,
      'name': playlist.name,
      'description': playlist.description,
      'artwork_path': playlist.artworkPath,
      'created_at': _ms(playlist.createdAt),
      'updated_at': _ms(playlist.updatedAt),
    });
    for (final entry in entries) {
      if (entry.playlistId != playlist.id) {
        throw ArgumentError('Entry belongs to a different playlist.');
      }
      await _writeTrack(txn, entry.track, entry.addedAt);
      await txn.insert('playlist_entries', {
        'entry_id': entry.entryId,
        'playlist_id': playlist.id,
        'track_id': entry.track.id,
        'position': entry.position,
        'added_at': _ms(entry.addedAt),
      });
    }
  });

  Future<LibraryBackup> readLibraryBackup() => _db.transaction(
    (txn) async => (
      favorites: await _readFavorites(txn),
      playlists: [
        for (final playlist in await _readPlaylists(txn))
          (
            playlist: playlist,
            entries: await _readPlaylistEntries(txn, playlist.id),
          ),
      ],
      listeningHistory: await _readHistory(txn),
    ),
  );

  Future<void> restoreLibraryBackup(LibraryBackup backup) async {
    await _db.transaction((txn) async {
      final written = <String>{};
      Future<void> restoreTrack(Track track, DateTime date) async {
        if (written.add(track.id)) await _writeTrack(txn, track, date);
      }

      for (final favorite in backup.favorites) {
        await restoreTrack(favorite.track, favorite.addedAt);
        await _upsert(txn, 'favorites', {
          'track_id': favorite.track.id,
          'added_at': _ms(favorite.addedAt),
        });
      }
      for (final data in backup.playlists) {
        final playlist = data.playlist;
        await _upsert(txn, 'user_playlists', {
          'id': playlist.id,
          'name': playlist.name,
          'description': playlist.description,
          'artwork_path': playlist.artworkPath,
          'created_at': _ms(playlist.createdAt),
          'updated_at': _ms(playlist.updatedAt),
        });
      }
      for (final data in backup.playlists) {
        for (final entry in data.entries) {
          await restoreTrack(entry.track, entry.addedAt);
          await txn.insert('playlist_entries', {
            'entry_id': entry.entryId,
            'playlist_id': entry.playlistId,
            'track_id': entry.track.id,
            'position': entry.position,
            'added_at': _ms(entry.addedAt),
          });
        }
      }
      for (final event in backup.listeningHistory) {
        await _writeListenEvent(txn, event);
      }
    });
    _historyUpdates.add(null);
  }

  Future<void> saveQueueSnapshot(
    QueueState state, {
    required int positionMs,
  }) async {
    await _db.transaction((txn) async {
      await txn.delete('queue_entries');
      final batch = txn.batch();
      for (final (position, entry) in state.entries.indexed) {
        // Duplicate entry IDs are invalid. A failed insert rolls back the entire snapshot.
        batch.insert('queue_entries', {
          'entry_id': entry.entryId,
          'track_id': entry.track.id,
          'position': position,
          'lane': entry.lane.name,
          'track_json': jsonEncode(entry.track.toJson()),
        });
      }
      await batch.commit(noResult: true);
      await _upsert(txn, 'queue_snapshot', {
        'id': 1,
        'current_entry_id': state.currentEntry?.entryId,
        'position_ms': positionMs,
        'repeat_mode': state.repeatMode.name,
        'shuffle_enabled': _flag(state.shuffleEnabled),
        'autoplay_enabled': _flag(state.autoplayEnabled),
        'revision': state.revision,
        'original_order_ids_json': jsonEncode(state.originalOrderIds),
        'updated_at': _ms(DateTime.now()),
      });
    });
  }

  Future<void> saveQueuePosition(int positionMs) async {
    await _db.update('queue_snapshot', {
      'position_ms': positionMs < 0 ? 0 : positionMs,
      'updated_at': _ms(DateTime.now()),
    }, where: 'id = 1');
  }

  Future<QueueCheckpoint?> loadQueueSnapshot() => _db.transaction((txn) async {
    final snapshots = await txn.query(
      'queue_snapshot',
      where: 'id = 1',
      limit: 1,
    );
    if (snapshots.isEmpty) return null;
    final snapshot = snapshots.single;
    final entries = (await txn.query('queue_entries', orderBy: 'position'))
        .map(
          (row) => QueueEntry(
            entryId: row['entry_id'] as String,
            lane: QueueLane.values.byName(row['lane'] as String),
            track: _trackSnapshot(row),
          ),
        )
        .toList();
    final currentId = snapshot['current_entry_id'];
    final currentIndex = entries.indexWhere(
      (entry) => entry.entryId == currentId,
    );
    return (
      state: QueueState(
        entries: entries,
        currentIndex: currentIndex,
        repeatMode: RepeatMode.values.byName(snapshot['repeat_mode'] as String),
        shuffleEnabled: snapshot['shuffle_enabled'] == 1,
        autoplayEnabled: snapshot['autoplay_enabled'] == 1,
        revision: snapshot['revision'] as int,
        originalOrderIds: (jsonDecode(
          snapshot['original_order_ids_json'] as String,
        ) as List).cast<String>(),
      ),
      positionMs: currentIndex >= 0 ? snapshot['position_ms'] as int : 0,
    );
  });

  Future<void> clearQueueSnapshot() => _db.transaction((txn) async {
    await txn.delete('queue_snapshot');
    await txn.delete('queue_entries');
  });

  Future<void> saveStreamCache(StreamCacheEntry lease) =>
      _upsert(_db, 'stream_cache', {
        'cache_key': lease.cacheKey,
        'video_id': lease.videoId,
        'url': lease.url.toString(),
        'client_name': lease.clientName,
        'headers_json': jsonEncode(lease.headers),
        'mime_type': lease.mimeType,
        'bitrate': lease.bitrate,
        'loudness_db': lease.loudnessDb,
        'expires_at': _ms(lease.expiresAt),
        'fetched_at': _ms(lease.fetchedAt),
      });

  Future<StreamCacheEntry?> getStreamCache(String key, {DateTime? now}) async =>
      _first(
        await _db.query(
          'stream_cache',
          where: 'cache_key = ? AND expires_at > ?',
          whereArgs: [key, _ms(now ?? DateTime.now())],
          limit: 1,
        ),
        (r) => StreamCacheEntry(
          cacheKey: key,
          videoId: r['video_id'] as String,
          url: Uri.parse(r['url'] as String),
          clientName: r['client_name'] as String,
          headers: _json(r['headers_json']).cast<String, String>(),
          mimeType: r['mime_type'] as String?,
          bitrate: r['bitrate'] as int?,
          loudnessDb: (r['loudness_db'] as num?)?.toDouble(),
          fetchedAt: _date(r, 'fetched_at'),
          expiresAt: _date(r, 'expires_at'),
        ),
      );

  Future<void> removeStreamCache(String key) =>
      _delete('stream_cache', 'cache_key', key);

  Future<void> saveLyricsCache(LyricsCacheEntry entry) =>
      _upsert(_db, 'lyrics_cache', {
        'cache_key': entry.cacheKey,
        'track_id': entry.document.trackId,
        'provider': entry.document.provider.name,
        'granularity': entry.document.granularity.name,
        'document_json': jsonEncode(entry.document.toJson()),
        'fetched_at': _ms(entry.fetchedAt),
        'expires_at': entry.expiresAt?.millisecondsSinceEpoch,
      });

  Future<LyricsCacheEntry?> getLyricsCache(String key, {DateTime? now}) async =>
      _first(
        await _db.query(
          'lyrics_cache',
          where: 'cache_key = ? AND (expires_at IS NULL OR expires_at > ?)',
          whereArgs: [key, _ms(now ?? DateTime.now())],
          limit: 1,
        ),
        (r) => LyricsCacheEntry(
          cacheKey: key,
          document: LyricsDocument.fromJson(_json(r['document_json'])),
          fetchedAt: _date(r, 'fetched_at'),
          expiresAt: r['expires_at'] == null ? null : _date(r, 'expires_at'),
        ),
      );

  Future<void> removeLyricsCache(String key) =>
      _delete('lyrics_cache', 'cache_key', key);

  Future<void> clearStreamCache() async => _db.delete('stream_cache');

  Future<void> clearLyricsCache() async => _db.delete('lyrics_cache');

  Future<void> pruneExpiredCaches({DateTime? now}) => _db.transaction((
    txn,
  ) async {
    final cutoff = _ms(now ?? DateTime.now());
    for (final table in ['stream_cache', 'lyrics_cache']) {
      await txn.delete(table, where: 'expires_at <= ?', whereArgs: [cutoff]);
    }
  });

  Future<void> saveLyricsPreference(LyricsPreference prefs) =>
      _upsert(_db, 'lyrics_prefs', {
        'track_id': prefs.trackId,
        'preferred_provider': prefs.preferredProvider?.name,
        'offset_ms': prefs.offsetMs,
      });

  Future<LyricsPreference?> getLyricsPreference(String trackId) async => _first(
    await _byKey('lyrics_prefs', 'track_id', trackId),
    (r) => LyricsPreference(
      trackId: trackId,
      offsetMs: r['offset_ms'] as int,
      preferredProvider: switch (r['preferred_provider']) {
        final String name => LyricsProviderId.values.byName(name),
        _ => null,
      },
    ),
  );

  Future<void> removeLyricsPreference(String trackId) =>
      _delete('lyrics_prefs', 'track_id', trackId);

  Future<void> saveDownload(DownloadRecord record) =>
      _upsert(_db, 'downloads', {
        'track_id': record.trackId,
        'file_path': record.filePath,
        'artwork_path': record.artworkPath,
        'status': record.status.name,
        'progress': record.progress,
        'bytes_downloaded': record.bytesDownloaded,
        'total_bytes': record.totalBytes,
        'mime_type': record.mimeType,
        'created_at': _ms(record.createdAt),
        'track_json': jsonEncode(record.track.toJson()),
      });

  Future<DownloadRecord?> getDownload(String trackId) async =>
      _first(await _byKey('downloads', 'track_id', trackId), _download);

  Future<List<DownloadRecord>> getDownloads({DownloadStatus? status}) async =>
      (await _db.query(
        'downloads',
        where: status == null ? null : 'status = ?',
        whereArgs: status == null ? null : [status.name],
        orderBy: 'created_at DESC, track_id',
      )).map(_download).toList();

  Future<void> removeDownload(String trackId) =>
      _delete('downloads', 'track_id', trackId);

  /// One stable event ID per play instance. A checkpoint replaces its heard time.
  Future<void> saveListenEvent(ListenEvent event) async {
    await _writeListenEvent(_db, event);
    _historyUpdates.add(null);
  }

  static Future<void> _writeListenEvent(
    DatabaseExecutor db,
    ListenEvent event,
  ) => _upsert(db, 'listen_events', {
    'id': event.id,
    'track_id': event.track.id,
    'started_at': _ms(event.startedAt),
    'heard_ms': event.heardMs,
    'track_json': jsonEncode(event.track.toJson()),
  });

  Future<ListenEvent?> getListenEvent(String id) async =>
      _first(await _byKey('listen_events', 'id', id), _listen);

  Future<void> removeListenEvent(String id) async {
    await _delete('listen_events', 'id', id);
    _historyUpdates.add(null);
  }

  Future<List<ListenEvent>> getRecentHistory({
    int limit = 50,
    int offset = 0,
  }) => _readHistory(_db, limit: _limit(limit), offset: _limit(offset));

  static Future<List<ListenEvent>> _readHistory(
    DatabaseExecutor db, {
    int? limit,
    int? offset,
  }) async => (await db.query(
    'listen_events',
    orderBy: 'started_at DESC, id DESC',
    limit: limit,
    offset: offset,
  )).map(_listen).toList();

  Future<void> saveSearch(String query, {DateTime? searchedAt}) async {
    final normalized = query.trim();
    if (normalized.isEmpty) return;
    await _upsert(_db, 'search_history', {
      'query': normalized,
      'searched_at': _ms(searchedAt ?? DateTime.now()),
    });
  }

  Future<List<SearchHistoryEntry>> getSearchHistory({int limit = 30}) async =>
      (await _db.query(
            'search_history',
            orderBy: 'searched_at DESC, query',
            limit: _limit(limit),
          ))
          .map(
            (row) => SearchHistoryEntry(
              row['query'] as String,
              _date(row, 'searched_at'),
            ),
          )
          .toList();

  Future<void> removeSearch(String query) =>
      _delete('search_history', 'query', query.trim());

  Future<void> clearSearchHistory() async => _db.delete('search_history');

  /// Ranks tracks by meaningful listens in the last 30 days, then by heard time.
  Future<List<Track>> getOnRepeatTracks({DateTime? now, int limit = 20}) async {
    final anchor = now ?? DateTime.now();
    final cutoff = _ms(anchor.subtract(const Duration(days: 30)));
    final end = _ms(anchor);
    return (await _db.rawQuery(
      '''
      WITH counts AS (
        SELECT track_id, COUNT(*) AS plays, SUM(heard_ms) AS heard
        FROM listen_events WHERE started_at BETWEEN ? AND ? AND heard_ms >= 30000 GROUP BY track_id
      )
      SELECT e.track_json FROM counts c JOIN listen_events e ON e.id = (
        SELECT id FROM listen_events WHERE track_id = c.track_id AND started_at BETWEEN ? AND ?
          AND heard_ms >= 30000 ORDER BY started_at DESC, id DESC LIMIT 1
      )
      ORDER BY c.plays DESC, c.heard DESC, c.track_id LIMIT ?
    ''',
      [cutoff, end, cutoff, end, _limit(limit)],
    )).map(_trackSnapshot).toList();
  }

  /// Old favorites from local listening history, excluding recently heard tracks.
  Future<List<Track>> getRediscoverTracks({
    DateTime? now,
    int limit = 20,
  }) async {
    final anchor = now ?? DateTime.now();
    final cutoff = _ms(anchor.subtract(const Duration(days: 30)));
    return (await _db.rawQuery(
      '''
      WITH counts AS (
        SELECT track_id, SUM(CASE WHEN heard_ms >= 30000 THEN 1 ELSE 0 END) AS plays,
          MAX(started_at) AS last_heard
        FROM listen_events WHERE started_at <= ? AND heard_ms > 0 GROUP BY track_id
        HAVING MAX(started_at) < ? AND SUM(CASE WHEN heard_ms >= 30000 THEN 1 ELSE 0 END) > 0
      )
      SELECT e.track_json FROM counts c JOIN listen_events e ON e.id = (
        SELECT id FROM listen_events WHERE track_id = c.track_id AND started_at = c.last_heard
          AND heard_ms > 0 ORDER BY id DESC LIMIT 1
      )
      ORDER BY c.plays DESC, c.last_heard ASC, c.track_id LIMIT ?
    ''',
      [_ms(anchor), cutoff, _limit(limit)],
    )).map(_trackSnapshot).toList();
  }

  Future<List<ArtistListeningStats>> getTopArtists({
    DateTime? since,
    int limit = 10,
  }) async => _topArtists(await _statsRows(since), _limit(limit));

  Future<ListeningStatsSummary> getListeningStats({
    DateTime? since,
    int topArtistLimit = 10,
  }) async {
    final rows = await _statsRows(since);
    return ListeningStatsSummary(
      listenCount: rows.length,
      heardMs: rows.fold(0, (sum, row) => sum + (row['heard_ms'] as int)),
      topArtists: _topArtists(rows, _limit(topArtistLimit)),
    );
  }

  Future<List<JsonMap>> _statsRows(DateTime? since) => _db.query(
    'listen_events',
    columns: ['track_json', 'heard_ms'],
    where: since == null ? 'heard_ms > 0' : 'heard_ms > 0 AND started_at >= ?',
    whereArgs: since == null ? null : [_ms(since)],
    orderBy: 'started_at DESC, id DESC',
  );

  static List<ArtistListeningStats> _topArtists(List<JsonMap> rows, int limit) {
    final totals = <String, ArtistListeningStats>{};
    for (final row in rows) {
      final heard = row['heard_ms'] as int;
      final credited = <String>{};
      for (final artist in _trackSnapshot(row).artists) {
        final key = artist.id == null
            ? 'name:${artist.name.trim().toLowerCase()}'
            : 'id:${artist.id}';
        if (!credited.add(key) || artist.name.trim().isEmpty) continue;
        final existing = totals[key];
        totals[key] = ArtistListeningStats(
          artist: existing?.artist ?? artist,
          listenCount: (existing?.listenCount ?? 0) + 1,
          heardMs: (existing?.heardMs ?? 0) + heard,
        );
      }
    }
    final ranked = totals.entries.toList()
      ..sort((a, b) {
        final byTime = b.value.heardMs.compareTo(a.value.heardMs);
        return byTime != 0 ? byTime : a.key.compareTo(b.key);
      });
    return ranked.take(limit).map((entry) => entry.value).toList();
  }

  Future<List<JsonMap>> _byKey(String table, String column, String value) =>
      _db.query(table, where: '$column = ?', whereArgs: [value], limit: 1);

  Future<void> _delete(String table, String column, String value) async =>
      _db.delete(table, where: '$column = ?', whereArgs: [value]);

  static Future<void> _upsert(
    DatabaseExecutor db,
    String table,
    JsonMap row,
  ) async =>
      db.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);

  static Future<void> _writeTrack(
    DatabaseExecutor db,
    Track track,
    DateTime updatedAt,
  ) async {
    final json = track.toJson();
    // Update in place to retain references and support the SQLite shipped on API 26.
    final values = <String, Object?>{
      'source': track.source.name,
      'title': track.title,
      'artists_json': jsonEncode(json['artists']),
      'album_json': track.album == null ? null : jsonEncode(json['album']),
      'duration_ms': track.durationMs,
      'artwork_url': track.artworkUrl,
      'local_uri': track.localUri,
      'is_explicit': _flag(track.isExplicit),
      'is_video': _flag(track.isVideo),
      'updated_at': _ms(updatedAt),
    };
    final updated = await db.update(
      'tracks',
      values,
      where: 'id = ?',
      whereArgs: [track.id],
    );
    if (updated == 0) await db.insert('tracks', {'id': track.id, ...values});
  }

  static T? _first<T>(List<JsonMap> rows, T Function(JsonMap) decode) =>
      rows.isEmpty ? null : decode(rows.first);
  static JsonMap _json(Object? value) => jsonDecode(value as String) as JsonMap;
  static DateTime _date(JsonMap row, String key) =>
      DateTime.fromMillisecondsSinceEpoch(row[key] as int, isUtc: true);
  static int _ms(DateTime value) => value.millisecondsSinceEpoch;
  static int _flag(bool value) => value ? 1 : 0;
  static int _limit(int value) => RangeError.checkNotNegative(value);

  static Track _track(JsonMap r) => Track.fromJson({
    'id': r['id'],
    'source': r['source'],
    'title': r['title'],
    'artists': jsonDecode(r['artists_json'] as String),
    'album': r['album_json'] == null ? null : _json(r['album_json']),
    'durationMs': r['duration_ms'],
    'artworkUrl': r['artwork_url'],
    'localUri': r['local_uri'],
    'isExplicit': r['is_explicit'] == 1,
    'isVideo': r['is_video'] == 1,
  });

  static Track _trackSnapshot(JsonMap r) =>
      Track.fromJson(_json(r['track_json']));

  static UserPlaylist _playlist(JsonMap r) => UserPlaylist(
    id: r['id'] as String,
    name: r['name'] as String,
    description: r['description'] as String?,
    artworkPath: r['artwork_path'] as String?,
    createdAt: _date(r, 'created_at'),
    updatedAt: _date(r, 'updated_at'),
  );

  static PlaylistEntry _playlistEntry(JsonMap r) => PlaylistEntry(
    entryId: r['entry_id'] as String,
    playlistId: r['playlist_id'] as String,
    track: _track(r),
    position: r['position'] as int,
    addedAt: _date(r, 'added_at'),
  );

  static DownloadRecord _download(JsonMap r) => DownloadRecord(
    track: _trackSnapshot(r),
    status: DownloadStatus.values.byName(r['status'] as String),
    createdAt: _date(r, 'created_at'),
    filePath: r['file_path'] as String?,
    artworkPath: r['artwork_path'] as String?,
    progress: (r['progress'] as num).toDouble(),
    bytesDownloaded: r['bytes_downloaded'] as int,
    totalBytes: r['total_bytes'] as int?,
    mimeType: r['mime_type'] as String?,
  );

  static ListenEvent _listen(JsonMap r) => ListenEvent(
    id: r['id'] as String,
    track: _trackSnapshot(r),
    startedAt: _date(r, 'started_at'),
    heardMs: r['heard_ms'] as int,
  );

  static const _schema = [
    '''CREATE TABLE tracks (
      id TEXT NOT NULL PRIMARY KEY, source TEXT NOT NULL, title TEXT NOT NULL,
      artists_json TEXT NOT NULL, album_json TEXT, duration_ms INTEGER,
      artwork_url TEXT, local_uri TEXT, is_explicit INTEGER NOT NULL,
      is_video INTEGER NOT NULL, updated_at INTEGER NOT NULL
    )''',
    '''CREATE TABLE favorites (
      track_id TEXT NOT NULL PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE, added_at INTEGER NOT NULL
    )''',
    '''CREATE TABLE user_playlists (
      id TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL, description TEXT, artwork_path TEXT,
      created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
    )''',
    '''CREATE TABLE playlist_entries (
      entry_id TEXT NOT NULL PRIMARY KEY, playlist_id TEXT NOT NULL REFERENCES user_playlists(id) ON DELETE CASCADE,
      track_id TEXT NOT NULL REFERENCES tracks(id) ON DELETE CASCADE, position INTEGER NOT NULL CHECK(position >= 0),
      added_at INTEGER NOT NULL
    )''',
    '''CREATE TABLE queue_snapshot (
      id INTEGER PRIMARY KEY CHECK(id = 1), current_entry_id TEXT, position_ms INTEGER NOT NULL CHECK(position_ms >= 0),
      repeat_mode TEXT NOT NULL, shuffle_enabled INTEGER NOT NULL, autoplay_enabled INTEGER NOT NULL,
      revision INTEGER NOT NULL, updated_at INTEGER NOT NULL, original_order_ids_json TEXT NOT NULL
    )''',
    '''CREATE TABLE queue_entries (
      entry_id TEXT NOT NULL PRIMARY KEY, track_id TEXT NOT NULL, position INTEGER NOT NULL UNIQUE,
      lane TEXT NOT NULL, track_json TEXT NOT NULL
    )''',
    '''CREATE TABLE stream_cache (
      cache_key TEXT NOT NULL PRIMARY KEY, video_id TEXT NOT NULL, url TEXT NOT NULL, client_name TEXT NOT NULL,
      headers_json TEXT NOT NULL, mime_type TEXT, bitrate INTEGER, loudness_db REAL,
      expires_at INTEGER NOT NULL, fetched_at INTEGER NOT NULL
    )''',
    '''CREATE TABLE lyrics_cache (
      cache_key TEXT NOT NULL PRIMARY KEY, track_id TEXT NOT NULL, provider TEXT NOT NULL, granularity TEXT NOT NULL,
      document_json TEXT NOT NULL, fetched_at INTEGER NOT NULL, expires_at INTEGER
    )''',
    '''CREATE TABLE lyrics_prefs (track_id TEXT NOT NULL PRIMARY KEY, preferred_provider TEXT, offset_ms INTEGER NOT NULL)''',
    '''CREATE TABLE downloads (
      track_id TEXT NOT NULL PRIMARY KEY, file_path TEXT, artwork_path TEXT, status TEXT NOT NULL,
      progress REAL NOT NULL, bytes_downloaded INTEGER NOT NULL, total_bytes INTEGER, mime_type TEXT,
      created_at INTEGER NOT NULL, track_json TEXT NOT NULL
    )''',
    '''CREATE TABLE listen_events (
      id TEXT NOT NULL PRIMARY KEY, track_id TEXT NOT NULL, started_at INTEGER NOT NULL,
      heard_ms INTEGER NOT NULL CHECK(heard_ms >= 0), track_json TEXT NOT NULL
    )''',
    '''CREATE TABLE search_history (query TEXT NOT NULL PRIMARY KEY, searched_at INTEGER NOT NULL)''',
    'CREATE INDEX playlist_entries_order ON playlist_entries (playlist_id, position)',
    'CREATE INDEX playlist_entries_track ON playlist_entries (track_id)',
    'CREATE INDEX listen_events_recent ON listen_events (started_at DESC, id DESC)',
    'CREATE INDEX listen_events_per_track ON listen_events (track_id, started_at DESC)',
    'CREATE INDEX stream_cache_expiry ON stream_cache (expires_at)',
    'CREATE INDEX lyrics_cache_expiry ON lyrics_cache (expires_at)',
    'CREATE INDEX search_history_recent ON search_history (searched_at DESC)',
  ];
}
