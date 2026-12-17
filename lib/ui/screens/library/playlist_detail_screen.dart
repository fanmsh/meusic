import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/constants/meusic_assets.dart';
import '../../../core/utils/result.dart';
import '../../../data/models/catalog_models.dart';
import '../../../data/models/playlist_models.dart';
import '../../../data/models/track.dart';
import '../../../providers/auth_providers.dart';
import '../../../providers/catalog_providers.dart';
import '../../../providers/core_providers.dart';
import '../../../providers/library_providers.dart';
import '../../components/add_to_playlist_sheet.dart';
import '../../components/artwork_image.dart';
import '../../components/section_header.dart';
import '../../components/shimmer_placeholders.dart';
import '../../components/track_tile.dart';
import '../google_account_controls.dart';
import '../screen_components.dart';

enum CollectionKind {
  favorites,
  downloads,
  localMusic,
  user,
  remote,
  youtubeAccount,
}

final downloadStorageProvider = FutureProvider.autoDispose<int>((ref) async {
  await ref.watch(downloadsProvider.future);
  return (await ref.watch(downloadManagerProvider.future)).storageSize();
});

final _liveDownloadsProvider =
    StreamProvider.autoDispose<Map<String, DownloadRecord>>((ref) async* {
      final manager = await ref.watch(downloadManagerProvider.future);
      final active = <String, DownloadRecord>{};
      await for (final record in manager.progress) {
        if (record.status == DownloadStatus.queued ||
            record.status == DownloadStatus.downloading) {
          active[record.trackId] = record;
        } else {
          active.remove(record.trackId);
        }
        yield Map.unmodifiable(active);
      }
    });

class PlaylistDetailScreen extends ConsumerStatefulWidget {
  const PlaylistDetailScreen(this.kind, {super.key, this.id});
  final CollectionKind kind;
  final String? id;
  @override
  ConsumerState<PlaylistDetailScreen> createState() =>
      _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends ConsumerState<PlaylistDetailScreen> {
  final _pages = Continuations<Track>();
  late final ScrollController _scroll = ScrollController()
    ..addListener(() {
      if (_isRemote && !_pages.failed && nearEnd(_scroll)) {
        _more();
      }
    });
  String _filter = '';
  bool _working = false;
  AuthRequiredFailure? _bulkAuthError;
  List<PlaylistEntry>? _pendingOrder;
  final _addingSuggestions = <String>{};

  PlaylistQuery _query([String? token]) =>
      (id: widget.id!, continuation: token);

  bool get _isYouTube => widget.kind == CollectionKind.youtubeAccount;
  bool get _isRemote => widget.kind == CollectionKind.remote || _isYouTube;

  FutureProvider<PlaylistDetail> _provider([String? token]) => _isYouTube
      ? youtubeAccountPlaylistProvider(_query(token))
      : playlistProvider(_query(token));

  void _resetPages() {
    _pages.reset();
    _bulkAuthError = null;
  }

  Future<void> _refresh() async {
    setState(_resetPages);
    if (_isYouTube) {
      ref.invalidate(youtubeAccountPlaylistProvider);
    } else {
      ref.invalidate(_provider());
    }
    try {
      await fetchCatalog(ref, _provider());
    } catch (_) {
      // The screen renders the provider's error state.
    }
  }

  void _more() {
    if (_working ||
        _bulkAuthError != null ||
        (_isYouTube && !ref.read(googleAuthProvider).isSignedIn)) {
      return;
    }
    final data = ref.read(_provider());
    if (data.isLoading || data.hasError) return;
    final cursor = data.value?.continuationToken;
    _pages.load(
      cursor,
      (token) async {
        final result = await fetchCatalog(ref, _provider(token));
        return (result.tracks, result.continuationToken);
      },
      () {
        if (mounted) setState(() {});
      },
    );
  }

  Future<void> _bulk(bool save) async {
    final context = this.context;
    final actions = ref.read(libraryActionsProvider);
    final session = _isYouTube ? ref.read(googleAuthProvider) : null;
    bool current() =>
        mounted &&
        (session == null || identical(session, ref.read(googleAuthProvider)));
    setState(() => _working = true);
    try {
      await reportAction(context, () async {
        try {
          final original = await fetchCatalog(ref, _provider());
          if (!current()) return;
          final list = [...original.tracks, ..._pages.items];
          var next = _pages.token(original.continuationToken);
          final visited = <String>{};
          while (current() && next != null && visited.add(next)) {
            final result = await fetchCatalog(ref, _provider(next));
            next = result.continuationToken;
            list.addAll(result.tracks);
          }
          if (!context.mounted || !current()) return;
          if (save) {
            final playlist = await actions.saveQueueAsPlaylist(
              original.title,
              list,
            );
            if (context.mounted) {
              context.push(detailPath('playlist/local', playlist.id));
            }
          } else {
            await downloadTracks(context, ref, list);
          }
        } on AuthRequiredFailure catch (error) {
          if (!_isYouTube) rethrow;
          if (current()) setState(() => _bulkAuthError = error);
        }
      });
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _rename() async {
    final context = this.context;
    final name = await showPlaylistNameDialog(
      context,
      title: 'Rename Playlist',
    );
    if (!context.mounted || name == null) return;
    await reportAction(
      context,
      () => ref.read(libraryActionsProvider).renamePlaylist(widget.id!, name),
    );
  }

  Future<void> _delete() async {
    final context = this.context;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete playlist?'),
        content: const Text('Tracks remain in your library.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!context.mounted || confirm != true) return;
    await reportAction(context, () async {
      await ref.read(libraryActionsProvider).deletePlaylist(widget.id!);
      if (context.mounted) {
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/library');
        }
      }
    });
  }

  Future<void> _addSuggestion(Track track) async {
    if (_addingSuggestions.contains(track.id)) return;
    setState(() => _addingSuggestions.add(track.id));
    final id = widget.id!;
    final context = this.context;
    try {
      await reportAction(context, () async {
        await ref.read(libraryActionsProvider).addTrackToPlaylist(id, track);
        if (!mounted) return;
        await ref.read(userPlaylistEntriesProvider(id).future);
        if (context.mounted) notice(context, 'Added to playlist.');
      });
    } finally {
      if (mounted) setState(() => _addingSuggestions.remove(track.id));
    }
  }

  @override
  void dispose() {
    _pages.reset();
    _scroll.dispose();
    super.dispose();
  }

  bool _matches(Track track) =>
      '${track.title} ${track.artists.map((artist) => artist.name).join(' ')}'
          .toLowerCase()
          .contains(_filter);

  @override
  Widget build(BuildContext context) {
    String? cover, description;
    String title;
    List<Track> tracks = [];
    List<PlaylistEntry> entries = [];
    final actions = <Widget>[];
    final extras = <Widget>[];
    final slivers = <Widget>[];
    AsyncValue<Object>? result;
    VoidCallback? retry;
    String? token;
    AuthRequiredFailure? authError;
    switch (widget.kind) {
      case CollectionKind.favorites:
        title = 'Favorites';
        cover = MeusicAssets.playlistFavoritesCover;
        final data = ref.watch(libraryProvider);
        result = data;
        retry = () => ref.invalidate(libraryProvider);
        tracks = data.value?.map((record) => record.track).toList() ?? [];
      case CollectionKind.downloads:
        title = 'Downloads';
        cover = MeusicAssets.playlistDownloadsCover;
        final data = ref.watch(downloadsProvider);
        final live = ref.watch(_liveDownloadsProvider).value;
        result = data;
        retry = () => ref.invalidate(downloadsProvider);
        final records = {
          for (final record in data.value ?? <DownloadRecord>[])
            record.trackId: record,
          ...?live,
        }.values.toList();
        tracks = records
            .where((record) => record.status == DownloadStatus.completed)
            .map(
              (record) => record.track.copyWith(
                source: TrackSource.offlineDownload,
                artworkUrl: record.artworkPath ?? record.track.artworkUrl,
              ),
            )
            .toList();
        final storage = ref.watch(downloadStorageProvider).value;
        if (storage != null) {
          description = '${storageLabel(storage)} used on this device';
        }
        final playlistTracks = tracks;
        slivers.add(
          SliverList.builder(
            itemCount: records.length,
            itemBuilder: (context, index) {
              final record = records[index];
              final playable = playlistTracks.indexWhere(
                (track) => track.id == record.trackId,
              );
              return _DownloadRow(
                record,
                onPlay: playable < 0
                    ? null
                    : () => playTracks(
                        context,
                        ref,
                        playlistTracks,
                        index: playable,
                        toggleIfCurrent: true,
                      ),
              );
            },
          ),
        );
      case CollectionKind.localMusic:
        title = 'Local Music';
        cover = MeusicAssets.playlistLocalCover;
        final data = ref.watch(localTracksProvider);
        result = data;
        retry = () => ref.invalidate(localTracksProvider);
        tracks = data.value ?? [];
        extras.add(
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.tonalIcon(
              icon: const Icon(Icons.folder_open),
              label: const Text('Scan Device Music'),
              onPressed: _working
                  ? null
                  : () async {
                      setState(() => _working = true);
                      await scanDevice(context, ref);
                      if (mounted) setState(() => _working = false);
                    },
            ),
          ),
        );
      case CollectionKind.user:
        final data = ref.watch(userPlaylistEntriesProvider(widget.id!));
        final playlistData = ref.watch(userPlaylistsProvider);
        final playlist = playlistData.value
            ?.where((playlist) => playlist.id == widget.id)
            .firstOrNull;
        title = playlist?.name ?? 'Your Playlist';
        cover = playlist?.artworkPath;
        description = playlist?.description;
        result = playlistData.hasError ? playlistData : data;
        retry = () {
          ref.invalidate(userPlaylistsProvider);
          ref.invalidate(userPlaylistEntriesProvider(widget.id!));
        };
        entries = _pendingOrder ?? data.value ?? [];
        tracks = entries.map((entry) => entry.track).toList();
        if (playlist != null) {
          actions.add(
            PopupMenuButton<String>(
              tooltip: 'Playlist actions',
              onSelected: (value) => value == 'rename' ? _rename() : _delete(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('Rename')),
                PopupMenuItem(value: 'delete', child: Text('Delete Playlist')),
              ],
            ),
          );
        }
        if (playlistData.hasValue && playlist == null) {
          extras.add(const ScreenMessage('This playlist no longer exists.'));
        }
        if (playlist != null) {
          extras.add(
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: TextField(
                decoration: const InputDecoration(
                  hintText: 'Filter playlist',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (text) =>
                    setState(() => _filter = text.trim().toLowerCase()),
              ),
            ),
          );
        }
        final visible = entries
            .where((entry) => _matches(entry.track))
            .toList();
        final playList = visible.map((entry) => entry.track).toList();
        if (_filter.isNotEmpty && visible.isEmpty && entries.isNotEmpty) {
          extras.add(const ScreenMessage('No tracks match the filter.'));
        }
        Widget item(
          BuildContext context,
          int index, {
          bool reorderable = false,
        }) {
          final entry = visible[index];
          return Dismissible(
            key: ValueKey(entry.entryId),
            direction: DismissDirection.endToStart,
            background: const Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Icon(Icons.delete_outline),
            ),
            confirmDismiss: (_) async {
              await reportAction(
                context,
                () => ref
                    .read(libraryActionsProvider)
                    .removePlaylistEntry(entry.entryId),
              );
              return false;
            },
            child: Row(
              children: [
                Expanded(
                  child: TrackTile(
                    track: entry.track,
                    swipePlayNext: false,
                    onTap: () => playTracks(
                      context,
                      ref,
                      playList,
                      index: index,
                      toggleIfCurrent: true,
                    ),
                  ),
                ),
                if (reorderable)
                  ReorderableDragStartListener(
                    index: index,
                    child: const Padding(
                      padding: EdgeInsets.all(10),
                      child: Icon(Icons.drag_handle),
                    ),
                  ),
              ],
            ),
          );
        }
        slivers.add(
          _filter.isEmpty
              ? SliverReorderableList(
                  itemCount: visible.length,
                  itemBuilder: (context, index) =>
                      item(context, index, reorderable: true),
                  onReorderItem: (from, to) async {
                    if (_pendingOrder != null) return;
                    final ordered = visible.toList();
                    ordered.insert(to, ordered.removeAt(from));
                    setState(() => _pendingOrder = ordered);
                    final provider = userPlaylistEntriesProvider(widget.id!);
                    await reportAction(context, () async {
                      await ref
                          .read(libraryActionsProvider)
                          .reorderPlaylistEntries(
                            widget.id!,
                            ordered.map((entry) => entry.entryId).toList(),
                          );
                      if (mounted) await ref.read(provider.future);
                    });
                    if (mounted) setState(() => _pendingOrder = null);
                  },
                )
              : SliverList.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, index) => item(context, index),
                ),
        );

        final seed = tracks.reversed
            .where((track) => track.source == TrackSource.ytMusic)
            .firstOrNull;
        if (playlist != null && seed != null && _filter.isEmpty) {
          final radio = ref.watch(
            radioProvider((id: seed.id, playlist: null, continuation: null)),
          );
          final seen = tracks.map((track) => track.id).toSet();
          final suggestions = (radio.value?.shelves ?? const <CatalogShelf>[])
              .expand((shelf) => shelf.items)
              .map((item) => item.track)
              .whereType<Track>()
              .where((track) => seen.add(track.id))
              .take(8)
              .toList();
          if (suggestions.isNotEmpty) {
            slivers.addAll([
              const SliverToBoxAdapter(child: SectionHeader('Suggested Songs')),
              SliverList.builder(
                itemCount: suggestions.length,
                itemBuilder: (context, index) {
                  final track = suggestions[index];
                  return TrackTile(
                    track: track,
                    showAlbum: false,
                    showMore: false,
                    swipePlayNext: false,
                    onTap: () => playTracks(
                      context,
                      ref,
                      suggestions,
                      index: index,
                      toggleIfCurrent: true,
                    ),
                    trailing: IconButton(
                      tooltip: 'Add ${track.title} to playlist',
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: _addingSuggestions.contains(track.id)
                          ? null
                          : () => _addSuggestion(track),
                    ),
                  );
                },
              ),
            ]);
          }
        }
      case CollectionKind.remote:
      case CollectionKind.youtubeAccount:
        if (_isYouTube) {
          final auth = ref.watch(googleAuthProvider);
          ref.listen(googleAuthProvider, (old, next) {
            if (old?.profile?.id != next.profile?.id ||
                old?.status != next.status) {
              _resetPages();
            }
          });
          if (!auth.isSignedIn) authError = const AuthRequiredFailure();
        }
        final data = ref.watch(_provider());
        final error = data.error ?? _bulkAuthError ?? _pages.error;
        if (_isYouTube && error is AuthRequiredFailure) authError ??= error;
        final playlist = authError == null && !data.isReloading
            ? data.value
            : null;
        result = data;
        retry = _refresh;
        title =
            playlist?.title ??
            (_isYouTube && widget.id == 'LL'
                ? 'Liked Videos & Music'
                : 'Playlist');
        cover = playlist?.artworkUrl;
        description = playlist?.description;
        token = playlist?.continuationToken;
        tracks = playlist == null ? [] : [...playlist.tracks, ..._pages.items];
        extras.add(
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: tracks.isEmpty || _working || _pages.busy
                    ? null
                    : () => _bulk(false),
                icon: const Icon(Icons.download_outlined),
                label: const Text('Download All'),
              ),
              TextButton.icon(
                onPressed: tracks.isEmpty || _working || _pages.busy
                    ? null
                    : () => _bulk(true),
                icon: const Icon(Icons.library_add_outlined),
                label: const Text('Save Copy to Library'),
              ),
            ],
          ),
        );
    }

    if (widget.kind != CollectionKind.user &&
        widget.kind != CollectionKind.downloads) {
      slivers.add(
        SliverList.builder(
          itemCount: tracks.length,
          itemBuilder: (context, index) => TrackTile(
            track: tracks[index],
            onTap: () => playTracks(
              context,
              ref,
              tracks,
              index: index,
              toggleIfCurrent: true,
            ),
          ),
        ),
      );
    }
    if (_isRemote && authError == null) {
      slivers.add(SliverToBoxAdapter(child: _pages.footer(token, _more)));
    }
    return MusicPage(
      title,
      actions: actions,
      controller: _scroll,
      onRefresh: _isRemote ? _refresh : null,
      slivers: slivers,
      children: [
        Center(child: ArtworkImage(source: cover, size: 180, radius: 18)),
        const SizedBox(height: 14),
        if (description != null && description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              description,
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        playPills(
          tracks.isEmpty ? null : () => playTracks(context, ref, tracks),
          tracks.isEmpty
              ? null
              : () => playTracks(context, ref, tracks, shuffle: true),
        ),
        ...extras,
        if (_working) const LinearProgressIndicator(),
        if (authError case final error?)
          GoogleSignInPrompt(error.message, retry: _refresh)
        else if (result.isLoading && (!result.hasValue || result.isReloading))
          const ShimmerPlaceholders.tracks()
        else if (result.hasError && (!result.hasValue || _isYouTube))
          ScreenMessage(
            _isYouTube && result.error is MeusicFailure
                ? (result.error! as MeusicFailure).message
                : 'Could not load this collection.',
            retry: retry,
          )
        else if (tracks.isEmpty)
          ScreenMessage(switch (widget.kind) {
            CollectionKind.localMusic => 'No local tracks yet. Scan your device and allow Android music access when prompted.',
            CollectionKind.downloads =>
              'Completed downloads are available to play offline.',
            _ => 'There are no tracks in this collection yet.',
          }),
      ],
    );
  }
}

class _DownloadRow extends ConsumerWidget {
  const _DownloadRow(this.record, {this.onPlay});
  final DownloadRecord record;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active =
        record.status == DownloadStatus.queued ||
        record.status == DownloadStatus.downloading;
    final actions = ref.read(libraryActionsProvider);
    return Column(
      children: [
        TrackTile(
          track: record.track,
          subtitle: record.status == DownloadStatus.completed
              ? storageLabel(record.bytesDownloaded)
              : record.status.name,
          onTap: onPlay,
          showMore: false,
          swipePlayNext: false,
          trailing: Wrap(
            children: [
              if (!active && onPlay == null)
                IconButton(
                  tooltip: 'Retry download',
                  icon: const Icon(Icons.refresh),
                  onPressed: () => downloadTracks(context, ref, [record.track]),
                ),
              IconButton(
                tooltip: active ? 'Cancel download' : 'Delete download',
                icon: Icon(active ? Icons.close : Icons.delete_outline),
                onPressed: () => reportAction(
                  context,
                  () => active
                      ? actions.cancelDownload(record.trackId)
                      : actions.deleteDownload(record.trackId),
                ),
              ),
            ],
          ),
        ),
        if (active)
          LinearProgressIndicator(
            value: record.totalBytes == null ? null : record.progress,
          ),
      ],
    );
  }
}
