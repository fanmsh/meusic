import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/constants/innertube_clients.dart';
import '../../../core/constants/meusic_assets.dart';
import '../../../core/utils/result.dart';
import '../../../data/auth/google_auth_service.dart';
import '../../../data/models/catalog_models.dart';
import '../../../data/models/playlist_models.dart';
import '../../../data/models/track.dart';
import '../../../data/youtube/youtube_links.dart';
import '../../../providers/auth_providers.dart';
import '../../../providers/library_providers.dart';
import '../../../providers/room_providers.dart';
import '../../components/add_to_playlist_sheet.dart';
import '../../components/artwork_image.dart';
import '../../components/media_card.dart';
import '../../components/section_header.dart';
import '../../components/shimmer_placeholders.dart';
import '../google_account_controls.dart';
import '../screen_components.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final _pages = Continuations<CatalogItem>();
  @override
  void dispose() {
    _pages.reset();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(_pages.reset);
    if (!ref.read(googleAuthProvider).isSignedIn) return;
    ref.invalidate(youtubeAccountPlaylistsProvider);
    try {
      await fetchCatalog(ref, youtubeAccountPlaylistsProvider(null));
    } catch (_) {
      // The provider exposes the failure in the playlist section.
    }
  }

  void _more(String? initial) {
    _pages.load(
      initial,
      (token) async {
        final next = await fetchCatalog(
          ref,
          youtubeAccountPlaylistsProvider(token),
        );
        return (
          next.shelves.expand((shelf) => shelf.items),
          next.continuationToken,
        );
      },
      () {
        if (mounted) setState(() {});
      },
    );
  }

  Future<void> _openByLink() async {
    final id = await showDialog<String>(
      context: context,
      builder: (_) => const _PlaylistLinkDialog(),
    );
    if (mounted && id != null) context.push(detailPath('playlist/remote', id));
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(googleAuthProvider);
    ref.listen(googleAuthProvider, (old, next) {
      if (old?.scopeKey != next.scopeKey || old?.status != next.status) {
        _pages.reset();
      }
    });
    final profile = auth.isSignedIn ? auth.profile : null;
    final busy = auth.status == GoogleAuthStatus.signingIn;
    final first = youtubeAccountPlaylistsProvider(null);
    if (profile != null) {
      ref.listen(first, (_, next) {
        if (next.isRefreshing) _pages.reset();
      });
    }
    final youtube = profile == null ? null : ref.watch(first);
    final initial = youtube?.value?.continuationToken;
    final continuationError = _pages.error;
    final youtubeError =
        youtube?.error ??
        (continuationError is AuthRequiredFailure ? continuationError : null);
    final playlists = ref.watch(userPlaylistsProvider);
    final recent = {
      for (final event
          in (ref.watch(listeningHistoryProvider).value ?? []).reversed)
        event.track.id: event.track,
    }.values.toList();
    final room = ref.watch(roomStateProvider).value;
    String count(int? items, String label) =>
        items == null ? label : '$items $label';
    return MusicPage(
      'Library',
      onRefresh: _refresh,
      children: [
        Material(
          color: Theme.of(context).colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (profile == null) ...[
                  Text(
                    'Sign in to YouTube Music',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const Text(
                    'Access your YouTube Music playlists, liked music & personalized Home',
                  ),
                  if (auth.error case final error?)
                    Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ] else
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: GoogleAccountAvatar(profile),
                    title: Text(profile.displayName ?? 'YouTube Music'),
                    subtitle: switch ([
                      if (profile.email.isNotEmpty) profile.email,
                      if (auth.isBrandAccount) 'Brand channel',
                    ]) {
                      [] => null,
                      final parts => Text(parts.join(' • ')),
                    },
                    trailing: IconButton(
                      tooltip: 'Refresh YouTube playlists',
                      icon: const Icon(Icons.refresh),
                      onPressed: busy ? null : _refresh,
                    ),
                  ),
                Wrap(
                  spacing: 8,
                  children: [
                    if (profile == null)
                      FilledButton.icon(
                        onPressed: busy
                            ? null
                            : () => signInWithGoogle(context, ref),
                        icon: const Icon(Icons.login_rounded),
                        label: Text(busy ? 'Signing in…' : 'Sign In'),
                      )
                    else ...[
                      TextButton.icon(
                        onPressed: busy
                            ? null
                            : () => switchYouTubeChannel(context, ref),
                        icon: const Icon(Icons.switch_account_outlined),
                        label: const Text('Switch Channel'),
                      ),
                      TextButton.icon(
                        onPressed: busy
                            ? null
                            : () => confirmGoogleSignOut(context, ref),
                        icon: const Icon(Icons.logout_rounded),
                        label: const Text('Sign Out'),
                      ),
                    ],
                    TextButton.icon(
                      onPressed: _openByLink,
                      icon: const Icon(Icons.link),
                      label: const Text('Open by Link'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (youtube != null) ...[
          const SectionHeader('YouTube Music Playlists'),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const ArtworkImage(
              source: MeusicAssets.playlistFavoritesCover,
              size: 44,
            ),
            title: const Text('Liked Music'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () =>
                context.push('/playlist/youtube/${MusicBrowseIds.likedMusic}'),
          ),
          if (youtubeError is AuthRequiredFailure)
            GoogleSignInPrompt(youtubeError.message, retry: _refresh)
          else if (youtubeError != null)
            ScreenMessage(
              youtubeError is MeusicFailure
                  ? youtubeError.message
                  : 'Could not load your YouTube playlists.',
              retry: _refresh,
            )
          else if (youtube.isLoading && !youtube.hasValue)
            const ShimmerPlaceholders.tracks()
          else ...[
            for (final item in {
              for (final item in [
                ...?youtube.value?.shelves.expand((shelf) => shelf.items),
                ..._pages.items,
              ])
                if (!const {'VLLM', 'LM', 'LL'}.contains(item.id)) item.id: item,
            }.values)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: ArtworkImage(source: item.artworkUrl, size: 44),
                title: Text(item.title),
                subtitle: item.subtitle == null ? null : Text(item.subtitle!),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(
                  detailPath(
                    'playlist/youtube',
                    item.playlistId ?? item.browseId ?? item.id,
                  ),
                ),
              ),
            if (!youtube.isLoading)
              _pages.footer(initial, () => _more(initial)),
          ],
        ],
        for (final (title, path, cover, subtitle) in [
          (
            'Favorites',
            '/library/favorites',
            MeusicAssets.playlistFavoritesCover,
            count(ref.watch(libraryProvider).value?.length, 'tracks'),
          ),
          (
            'Downloads',
            '/library/downloads',
            MeusicAssets.playlistDownloadsCover,
            count(
              ref
                  .watch(downloadsProvider)
                  .value
                  ?.where((record) => record.status == DownloadStatus.completed)
                  .length,
              'tracks',
            ),
          ),
          (
            'Local Music',
            '/library/local',
            MeusicAssets.playlistLocalCover,
            count(ref.watch(localTracksProvider).value?.length, 'tracks'),
          ),
          (
            'Listening Recap',
            '/library/stats',
            MeusicAssets.placeholderAlbum,
            count(
              ref.watch(listeningStatsProvider).value?.listenCount,
              'plays',
            ),
          ),
          (
            'Me & U Rooms',
            '/me-and-u',
            MeusicAssets.heroBanner,
            (room?.roomId.isNotEmpty ?? false)
                ? '1 active room'
                : '0 active rooms',
          ),
        ])
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: ArtworkImage(source: cover, size: 48),
            title: Text(title),
            subtitle: Text(subtitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(path),
          ),
        const Divider(),
        const SectionHeader('Your Playlists'),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('New Playlist'),
            onPressed: () async {
              final name = await showPlaylistNameDialog(context);
              if (!context.mounted || name == null) return;
              await reportAction(context, () async {
                final playlist = await ref
                    .read(libraryActionsProvider)
                    .createPlaylist(name);
                if (context.mounted) {
                  context.push(detailPath('playlist/local', playlist.id));
                }
              });
            },
          ),
        ),
        if (playlists.hasError)
          ScreenMessage(
            'Could not read playlists.',
            retry: () => ref.invalidate(userPlaylistsProvider),
          ),
        for (final playlist in playlists.value ?? <UserPlaylist>[])
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: ArtworkImage(source: playlist.artworkPath, size: 44),
            title: Text(playlist.name),
            trailing: const Icon(Icons.chevron_right),
            onTap: () =>
                context.push(detailPath('playlist/local', playlist.id)),
          ),
        const SectionHeader('Recently Played'),
        if (recent.isEmpty)
          const ScreenMessage('Your recently played music will appear here.'),
        LayoutBuilder(
          builder: (context, size) => Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final track in recent.reversed.take(12))
                SizedBox(
                  width: (size.maxWidth - 12) / 2,
                  child: _RecentTrack(track),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PlaylistLinkDialog extends StatefulWidget {
  const _PlaylistLinkDialog();

  @override
  State<_PlaylistLinkDialog> createState() => _PlaylistLinkDialogState();
}

class _PlaylistLinkDialogState extends State<_PlaylistLinkDialog> {
  var _input = '';
  String? _error;

  void _open() {
    final id = extractYouTubePlaylistId(_input);
    if (id == null) {
      setState(() => _error = 'Enter a valid YouTube playlist URL or ID.');
    } else {
      Navigator.pop(context, id);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Open Playlist by Link'),
    content: TextField(
      autofocus: true,
      keyboardType: TextInputType.url,
      decoration: InputDecoration(
        labelText: 'Playlist URL or ID',
        errorText: _error,
      ),
      onChanged: (value) => _input = value,
      onSubmitted: (_) => _open(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _open, child: const Text('Open Playlist')),
    ],
  );
}

class _RecentTrack extends ConsumerWidget {
  const _RecentTrack(this.track);
  final Track track;
  @override
  Widget build(BuildContext context, WidgetRef ref) => MediaCard(
    title: track.title,
    subtitle: track.artists.map((artist) => artist.name).join(', '),
    artworkUrl: ArtworkImage.sourceFor(track),
    onTap: () => playTracks(context, ref, [track], toggleIfCurrent: true),
  );
}
