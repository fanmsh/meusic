import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../providers/catalog_providers.dart';
import '../../../providers/player_providers.dart';
import '../../components/artwork_image.dart';
import '../../components/shimmer_placeholders.dart';
import '../screen_components.dart';

class AlbumScreen extends ConsumerWidget {
  const AlbumScreen({super.key, required this.id});
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = albumProvider(id);
    return ref
        .watch(provider)
        .when(
          loading: () =>
              const MusicPage('Album', children: [ShimmerPlaceholders.shelf()]),
          error: (_, _) => MusicPage(
            'Album',
            children: [
              ScreenMessage(
                'Could not load album.',
                retry: () => ref.invalidate(provider),
              ),
            ],
          ),
          data: (data) {
            final palette = ref
                .watch(artworkPaletteProvider(data.album.artworkUrl))
                .value;
            return MusicPage(
              data.album.title,
              tint: palette?.primary.withValues(alpha: .4),
              children: [
                Center(
                  child: ArtworkImage(
                    source: data.album.artworkUrl,
                    size: 220,
                    radius: 18,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  data.album.title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  children: [
                    for (final artist in data.artists)
                      if (artist.id case final artistId?)
                        TextButton(
                          onPressed: () =>
                              context.push(detailPath('artist', artistId)),
                          child: Text(artist.name),
                        )
                      else
                        Text(artist.name),
                  ],
                ),
                Text(
                  [
                    if (data.year != null) '${data.year}',
                    '${data.tracks.length} tracks',
                  ].join(' · '),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 14),
                playPills(
                  data.tracks.isEmpty
                      ? null
                      : () => playTracks(context, ref, data.tracks),
                  data.tracks.isEmpty
                      ? null
                      : () => playTracks(
                          context,
                          ref,
                          data.tracks,
                          shuffle: true,
                        ),
                ),
                if (data.description case final description?)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      description,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                TrackRows(data.tracks, numbered: true),
                if (data.tracks.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => downloadTracks(context, ref, data.tracks),
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Download Album'),
                  ),
              ],
            );
          },
        );
  }
}
