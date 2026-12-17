import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/utils/formatters.dart';
import '../../../providers/library_providers.dart';
import '../../components/section_header.dart';
import '../screen_components.dart';

class StatsScreen extends ConsumerWidget {
  const StatsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(listeningStatsProvider);
    final repeat = ref.watch(onRepeatTracksProvider).value ?? [];
    final rediscover = ref.watch(rediscoverTracksProvider).value ?? [];
    final history = ref.watch(listeningHistoryProvider).value ?? [];
    return MusicPage(
      'Listening Recap',
      children: [
        stats.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => ScreenMessage(
            'Could not read listening stats.',
            retry: () => ref.invalidate(listeningStatsProvider),
          ),
          data: (summary) => Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Wrap(
                spacing: 32,
                runSpacing: 12,
                children: [
                  _Metric(
                    MeusicFormatters.duration(
                      Duration(milliseconds: summary.heardMs),
                    ),
                    'Total listening time',
                  ),
                  _Metric('${summary.listenCount}', 'Total plays'),
                ],
              ),
            ),
          ),
        ),
        if (repeat.isEmpty) ...[
          const SectionHeader('On Repeat'),
          const ScreenMessage('Not enough listening history yet.'),
        ] else
          CatalogCarousel(trackShelf('On Repeat', repeat)),
        const SectionHeader('Top Artists'),
        for (final artist in stats.value?.topArtists ?? [])
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(artist.artist.name),
            subtitle: Text('${artist.listenCount} plays'),
            onTap: artist.artist.id == null
                ? null
                : () => context.push(detailPath('artist', artist.artist.id!)),
          ),
        if (rediscover.isEmpty) ...[
          const SectionHeader('Rediscover'),
          const ScreenMessage('Older favorites will appear here.'),
        ] else
          CatalogCarousel(trackShelf('Rediscover', rediscover)),
        const SectionHeader('Recent History'),
        if (history.isEmpty)
          const ScreenMessage('No recent plays.')
        else
          TrackRows(history.map((event) => event.track).toList()),
      ],
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(this.value, this.label);
  final String value, label;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(value, style: Theme.of(context).textTheme.headlineMedium),
      Text(label),
    ],
  );
}
