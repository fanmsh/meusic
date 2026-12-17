import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../core/utils/result.dart';
import '../data/db/meusic_database.dart';
import '../data/models/playlist_models.dart';
import '../data/models/track.dart';
import 'core_providers.dart';

final libraryProvider =
    AsyncNotifierProvider<LibraryController, List<FavoriteRecord>>(
      LibraryController.new,
    );

class LibraryController extends AsyncNotifier<List<FavoriteRecord>> {
  @override
  Future<List<FavoriteRecord>> build() async =>
      (await ref.watch(databaseProvider.future)).getFavorites();

  Future<void> setFavorite(Track track, bool favorite) async {
    final db = await ref.read(databaseProvider.future);
    if (favorite) {
      await db.setFavorite(track);
    } else {
      await db.removeFavorite(track.id);
    }
    if (ref.mounted) ref.invalidateSelf();
  }
}

final localTracksProvider = FutureProvider<List<Track>>(
  (ref) async =>
      (await ref.watch(databaseProvider.future))
          .getTracks(source: TrackSource.local),
);

final downloadProgressProvider = StreamProvider<DownloadRecord>((ref) async* {
  yield* (await ref.watch(downloadManagerProvider.future)).progress;
});
final downloadsProvider = FutureProvider<List<DownloadRecord>>((ref) async {
  ref.listen(downloadProgressProvider, (_, update) {
    if (update.value case final DownloadRecord record
        when record.status != DownloadStatus.downloading) {
      ref.invalidateSelf();
    }
  });
  return (await ref.watch(databaseProvider.future)).getDownloads();
});
final userPlaylistsProvider = FutureProvider<List<UserPlaylist>>(
  (ref) async => (await ref.watch(databaseProvider.future)).getPlaylists(),
);
final userPlaylistEntriesProvider = FutureProvider.autoDispose
    .family<List<PlaylistEntry>, String>(
      (ref, id) async =>
          (await ref.watch(databaseProvider.future)).getPlaylistEntries(id),
    );
FutureProvider<T> _withHistory<T>(Future<T> Function(MeusicDatabase) load) =>
    FutureProvider<T>((ref) async {
      final db = await ref.watch(databaseProvider.future);
      if (!ref.mounted) throw StateError('Library provider disposed.');
      final sub = db.historyUpdates.listen((_) => ref.invalidateSelf());
      ref.onDispose(sub.cancel);
      return load(db);
    });

final listeningHistoryProvider = _withHistory((db) => db.getRecentHistory());
final listeningStatsProvider = _withHistory((db) => db.getListeningStats());
final onRepeatTracksProvider = _withHistory((db) => db.getOnRepeatTracks());
final rediscoverTracksProvider = _withHistory((db) => db.getRediscoverTracks());
final topArtistsProvider = _withHistory((db) => db.getTopArtists());
final searchHistoryProvider = FutureProvider<List<SearchHistoryEntry>>(
  (ref) async => (await ref.watch(databaseProvider.future)).getSearchHistory(),
);

final isFavoriteProvider = Provider.autoDispose.family<bool, String>(
  (ref, id) => ref.watch(
    libraryProvider.select(
      (items) => items.value?.any((item) => item.track.id == id) ?? false,
    ),
  ),
);
final isDownloadedProvider = Provider.autoDispose.family<bool, String>(
  (ref, id) => ref.watch(
    downloadsProvider.select(
      (items) =>
          items.value?.any(
            (item) =>
                item.trackId == id && item.status == DownloadStatus.completed,
          ) ??
          false,
    ),
  ),
);

final libraryActionsProvider = Provider<LibraryActions>(LibraryActions.new);

class LibraryActions {
  LibraryActions(this.ref);
  final Ref ref;
  Future<Result<List<Track>>> scanLocal() async {
    final outcome = await (await ref.read(localAudioServiceProvider.future))
        .scan();
    if (ref.mounted) ref.invalidate(localTracksProvider);
    return outcome;
  }

  Future<MeusicDatabase> get _db => ref.read(databaseProvider.future);

  String _name(String name) {
    final value = name.trim();
    if (value.isEmpty) throw ArgumentError('Enter a playlist name.');
    return value;
  }

  UserPlaylist _playlist(String name, {String? description}) {
    final now = DateTime.now();
    return UserPlaylist(
      id: const Uuid().v4(),
      name: _name(name),
      description: description?.trim(),
      createdAt: now,
      updatedAt: now,
    );
  }

  void _refreshPlaylists([String? playlistId]) {
    if (!ref.mounted) return;
    ref.invalidate(userPlaylistsProvider);
    if (playlistId != null) {
      ref.invalidate(userPlaylistEntriesProvider(playlistId));
    }
  }

  Future<UserPlaylist> createPlaylist(
    String name, {
    String? description,
  }) async {
    final playlist = _playlist(name, description: description);
    await (await _db).savePlaylist(playlist);
    _refreshPlaylists();
    return playlist;
  }

  Future<void> renamePlaylist(String id, String name) async {
    final db = await _db;
    final playlist = await db.getPlaylist(id);
    if (playlist == null) return;
    await db.savePlaylist(
      UserPlaylist(
        id: id,
        name: _name(name),
        description: playlist.description,
        artworkPath: playlist.artworkPath,
        createdAt: playlist.createdAt,
        updatedAt: DateTime.now(),
      ),
    );
    _refreshPlaylists();
  }

  Future<void> deletePlaylist(String id) async {
    await (await _db).deletePlaylist(id);
    _refreshPlaylists(id);
  }

  Future<void> addTrackToPlaylist(String playlistId, Track track) async {
    await (await _db).appendPlaylistTrack(
      playlistId,
      track,
      entryId: const Uuid().v4(),
      now: DateTime.now(),
    );
    _refreshPlaylists(playlistId);
  }

  Future<void> removePlaylistEntry(String entryId) async {
    final db = await _db;
    final entry = await db.getPlaylistEntry(entryId);
    await db.removePlaylistEntry(entryId);
    _refreshPlaylists(entry?.playlistId);
  }

  Future<void> reorderPlaylistEntries(
    String playlistId,
    List<String> orderedEntryIds,
  ) async {
    await (await _db).reorderPlaylistEntries(playlistId, orderedEntryIds);
    _refreshPlaylists(playlistId);
  }

  Future<UserPlaylist> saveQueueAsPlaylist(
    String name,
    List<Track> tracks,
  ) async {
    final playlist = _playlist(name);
    await (await _db).savePlaylistWithEntries(playlist, [
      for (final (index, track) in tracks.indexed)
        PlaylistEntry(
          entryId: const Uuid().v4(),
          playlistId: playlist.id,
          track: track,
          position: index,
          addedAt: playlist.createdAt,
        ),
    ]);
    _refreshPlaylists();
    return playlist;
  }

  Future<Result<DownloadRecord>> downloadTrack(Track track) async {
    final result = await (await ref.read(downloadManagerProvider.future))
        .download(track);
    if (ref.mounted) ref.invalidate(downloadsProvider);
    return result;
  }

  Future<void> cancelDownload(String trackId) async =>
      (await ref.read(downloadManagerProvider.future)).cancel(trackId);

  Future<void> recordSearch(String query) async {
    await (await _db).saveSearch(query);
    if (ref.mounted) ref.invalidate(searchHistoryProvider);
  }

  Future<void> removeSearch(String query) async {
    await (await _db).removeSearch(query);
    if (ref.mounted) ref.invalidate(searchHistoryProvider);
  }

  Future<void> clearSearchHistory() async {
    await (await _db).clearSearchHistory();
    if (ref.mounted) ref.invalidate(searchHistoryProvider);
  }

  Future<void> deleteDownload(String id) async {
    await (await ref.read(downloadManagerProvider.future)).delete(id);
    if (ref.mounted) ref.invalidate(downloadsProvider);
  }
}
