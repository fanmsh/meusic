import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/utils/formatters.dart';
import '../../data/models/track.dart';
import '../../providers/catalog_providers.dart';
import '../../providers/core_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_providers.dart';
import 'add_to_playlist_sheet.dart';
import 'artwork_image.dart';
import 'glass_panel.dart';

Future<void> openTrackArtist(
  BuildContext context,
  WidgetRef ref,
  Track track,
) async {
  final artists = track.openableArtists();
  if (artists.isEmpty) return;

  final artist = artists.length == 1
      ? artists.single
      : await showDialog<ArtistRef>(
          context: context,
          builder: (context) => SimpleDialog(
            title: const Text('Go to Artist'),
            children: [
              for (final artist in artists)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, artist),
                  child: Text(artist.name.trim()),
                ),
            ],
          ),
        );
  if (!context.mounted || artist == null) return;
  final router = GoRouter.of(context);
  ref.read(playerExpandedProvider.notifier).setExpanded(false);
  router.push('/artist/${Uri.encodeComponent(artist.id!)}');
}

enum _TrackAction {
  next,
  queue,
  favorite,
  playlist,
  radio,
  download,
  removeDownload,
  artist,
  album,
  share,
}

Future<void> showTrackContextSheet(
  BuildContext context,
  WidgetRef ref,
  Track track,
) async {
  final action = await showMeusicSheet<_TrackAction>(
    context,
    (_) => _TrackContextSheet(track: track),
  );
  if (action == null || !context.mounted) return;
  final album = track.album?.id;
  try {
    switch (action) {
      case _TrackAction.next:
        await (await ref.read(audioHandlerProvider.future)).playNext([track]);
        if (context.mounted) showMeusicMessage(context, 'Playing next');
      case _TrackAction.queue:
        await (await ref.read(audioHandlerProvider.future)).addTracks([track]);
        if (context.mounted) showMeusicMessage(context, 'Added to Up Next');
      case _TrackAction.favorite:
        final favorite = ref.read(isFavoriteProvider(track.id));
        await ref.read(libraryProvider.notifier).setFavorite(track, !favorite);
      case _TrackAction.playlist:
        if (await showAddToPlaylistSheet(context, track) == true &&
            context.mounted) {
          showMeusicMessage(context, 'Added to playlist');
        }
      case _TrackAction.radio:
        final catalog = await ref.read(catalogRepositoryProvider.future);
        final page = catalogValue(await catalog.radio(track.id));
        final seen = {track.id};
        final related = page.shelves
            .expand((s) => s.items)
            .map((item) => item.track)
            .whereType<Track>()
            .where((item) => seen.add(item.id))
            .toList();
        if (!context.mounted) return;
        await (await ref.read(audioHandlerProvider.future))
            .setQueueAndPlay([track, ...related]);
      case _TrackAction.download:
        final result = await ref
            .read(libraryActionsProvider)
            .downloadTrack(track);
        catalogValue(result);
        if (context.mounted) showMeusicMessage(context, 'Downloaded');
      case _TrackAction.removeDownload:
        await ref.read(libraryActionsProvider).deleteDownload(track.id);
        if (context.mounted) showMeusicMessage(context, 'Download removed');
      case _TrackAction.artist:
        await openTrackArtist(context, ref, track);
      case _TrackAction.album:
        final router = GoRouter.of(context);
        ref.read(playerExpandedProvider.notifier).setExpanded(false);
        router.push('/album/${Uri.encodeComponent(album!)}');
      case _TrackAction.share:
        final box = context.findRenderObject();
        final origin = box is RenderBox && box.hasSize
            ? box.localToGlobal(Offset.zero) & box.size
            : null;
        final artistNames = MeusicFormatters.artistList(track.artists);
        await SharePlus.instance.share(
          ShareParams(
            text: [
              track.title,
              if (artistNames.isNotEmpty) artistNames,
              if (track.source == TrackSource.ytMusic)
                Uri.https('music.youtube.com', '/watch', {
                  'v': track.id,
                }).toString(),
            ].join('\n'),
            sharePositionOrigin: origin,
          ),
        );
    }
  } catch (_) {
    if (context.mounted) {
      showMeusicMessage(context, 'Could not complete this action.');
    }
  }
}

class _TrackContextSheet extends ConsumerWidget {
  const _TrackContextSheet({required this.track});
  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favorite = ref.watch(isFavoriteProvider(track.id));
    final downloaded =
        track.source == TrackSource.offlineDownload ||
        ref.watch(isDownloadedProvider(track.id));
    Widget row(_TrackAction action, IconData icon, String label) => ListTile(
      leading: Icon(icon),
      title: Text(label),
      onTap: () => Navigator.pop(context, action),
    );
    return ListView(
      shrinkWrap: true,
      children: [
        ListTile(
          leading: ArtworkImage(track: track, size: 52),
          title: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            MeusicFormatters.artistList(track.artists),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const Divider(),
        row(_TrackAction.next, Icons.playlist_play, 'Play Next'),
        row(_TrackAction.queue, Icons.playlist_add, 'Add to Queue'),
        row(
          _TrackAction.favorite,
          favorite ? Icons.favorite : Icons.favorite_border,
          favorite ? 'Unfavorite' : 'Favorite',
        ),
        row(
          _TrackAction.playlist,
          Icons.library_add_outlined,
          'Add to Playlist',
        ),
        if (track.source == TrackSource.ytMusic)
          row(_TrackAction.radio, Icons.radio, 'Start Radio'),
        if (downloaded)
          row(
            _TrackAction.removeDownload,
            Icons.download_done,
            'Remove Download',
          )
        else if (track.source == TrackSource.ytMusic)
          row(_TrackAction.download, Icons.download_outlined, 'Download'),
        if (track.openableArtists().isNotEmpty)
          row(_TrackAction.artist, Icons.person_outline, 'Go to Artist'),
        if (track.album?.id != null)
          row(_TrackAction.album, Icons.album_outlined, 'Go to Album'),
        row(_TrackAction.share, Icons.ios_share, 'Share'),
      ],
    );
  }
}
