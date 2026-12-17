import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../providers/catalog_providers.dart';
import '../../components/artwork_image.dart';
import '../../components/section_header.dart';
import '../../components/shimmer_placeholders.dart';
import '../screen_components.dart';

class ArtistScreen extends ConsumerWidget {
  const ArtistScreen({super.key, required this.id});
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = artistProvider(id);
    return ref
        .watch(provider)
        .when(
          loading: () => const MusicPage(
            'Artist',
            children: [ShimmerPlaceholders.shelf()],
          ),
          error: (_, _) => MusicPage(
            'Artist',
            children: [
              ScreenMessage(
                'Could not load artist.',
                retry: () => ref.invalidate(provider),
              ),
            ],
          ),
          data: (data) => MusicPage(
            data.artist.name,
            headerHeight: 286,
            header: Stack(
              fit: StackFit.expand,
              children: [
                ArtworkImage(source: data.artworkUrl, radius: 0, artist: true),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black54,
                        Colors.transparent,
                        Colors.black87,
                      ],
                      stops: [0, .35, 1],
                    ),
                  ),
                ),
              ],
            ),
            children: [
              if (data.audience case final audience?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(audience),
                ),
              playPills(
                data.topTracks.isEmpty
                    ? null
                    : () => playTracks(context, ref, data.topTracks),
                data.topTracks.isEmpty
                    ? null
                    : () => startRadio(
                        context,
                        ref,
                        data.topTracks.first,
                        playlist: data.radioPlaylistId,
                      ),
                label: 'Radio',
                icon: Icons.sensors,
              ),
              if (data.topTracks.isNotEmpty) ...[
                const SectionHeader('Top Songs'),
                TrackRows(data.topTracks),
              ],
              for (final shelf in data.shelves) CatalogCarousel(shelf),
              if (data.description case final description?) ...[
                const SectionHeader('About'),
                Text(description),
              ],
            ],
          ),
        );
  }
}
