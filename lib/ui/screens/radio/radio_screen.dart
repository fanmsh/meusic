import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/constants/meusic_assets.dart';
import '../../../data/models/track.dart';
import '../../../providers/catalog_providers.dart';
import '../../../providers/library_providers.dart';
import '../../components/artwork_image.dart';
import '../../components/media_card.dart';
import '../../components/section_header.dart';
import '../screen_components.dart';

class RadioScreen extends ConsumerWidget {
  const RadioScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seeds = <String, Track>{
      for (final track in [
        ...?ref.watch(onRepeatTracksProvider).value,
        ...?ref.watch(libraryProvider).value?.map((record) => record.track),
        ...?ref
            .watch(listeningHistoryProvider)
            .value
            ?.map((event) => event.track),
      ])
        if (track.source != TrackSource.local) track.id: track,
    }.values.take(8).toList();
    final recommendations = ref
        .watch(homeProvider(null))
        .value
        ?.shelves
        .where(
          (shelf) => RegExp(
            r'mix|radio|station',
            caseSensitive: false,
          ).hasMatch(shelf.title),
        );
    return MusicPage(
      'Radio',
      children: [
        MediaCard(
          title: 'Me & U',
          subtitle: 'Listen Together',
          artworkUrl: MeusicAssets.heroBanner,
          style: MediaCardStyle.editorial,
          onTap: () => context.push('/me-and-u'),
        ),
        const SectionHeader('Quick Radio Starters'),
        if (seeds.isEmpty)
          const ScreenMessage(
            'Play or favorite a YouTube Music song to seed a station.',
          ),
        for (final track in seeds)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: ArtworkImage(track: track, size: 44),
            title: Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              track.artists.map((artist) => artist.name).join(', '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.sensors_rounded),
            onTap: () => startRadio(context, ref, track),
          ),
        const SectionHeader('Recommended Mixes'),
        if (recommendations == null || recommendations.isEmpty)
          const ScreenMessage(
            'More mixes will appear when recommendations are available.',
          )
        else
          for (final shelf in recommendations) CatalogCarousel(shelf),
      ],
    );
  }
}
