import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/meusic_theme.dart';
import '../../../data/models/catalog_models.dart';
import '../../../providers/catalog_providers.dart';
import '../../../providers/core_providers.dart';
import '../../components/section_header.dart';
import '../../components/shimmer_placeholders.dart';
import '../screen_components.dart';

class ExploreScreen extends ConsumerStatefulWidget {
  const ExploreScreen({super.key});
  @override
  ConsumerState<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends ConsumerState<ExploreScreen> {
  int _seed = Random().nextInt(1 << 31);

  Future<void> _refresh() async {
    setState(() => _seed++);
    ref.read(catalogRepositoryProvider).value?.invalidateExplore();
    ref.invalidate(newReleasesProvider(null));
    ref.invalidate(chartsProvider(null));
    ref.invalidate(moodsProvider);
    try {
      await Future.wait([
        ref.read(newReleasesProvider(null).future),
        ref.read(chartsProvider(null).future),
        ref.read(moodsProvider.future),
      ]);
    } catch (_) {
      // Each section displays its own error.
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget shelf(
      String title,
      AsyncValue<BrowsePage> page,
      VoidCallback retry, {
      bool editorial = false,
    }) => page.when(
      loading: () => Column(
        children: [SectionHeader(title), const ShimmerPlaceholders.shelf()],
      ),
      error: (_, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(title),
          ScreenMessage('Could not load $title.', retry: retry),
        ],
      ),
      data: (data) => data.shelves.isEmpty
          ? Column(
              children: [
                SectionHeader(title),
                const ScreenMessage('Nothing here yet.'),
              ],
            )
          : Column(
              children: [
                for (final (index, section) in data.shelves.indexed)
                  CatalogCarousel(
                    section,
                    title: index == 0 ? title : null,
                    editorial: editorial,
                  ),
              ],
            ),
    );
    return MusicPage(
      'Explore',
      onRefresh: _refresh,
      children: [
        shelf(
          'New Releases',
          ref.watch(newReleasesProvider(null)),
          () => ref.invalidate(newReleasesProvider(null)),
        ),
        shelf(
          'Charts',
          ref.watch(chartsProvider(null)),
          () => ref.invalidate(chartsProvider(null)),
          editorial: true,
        ),
        const SectionHeader('Moods & Genres'),
        ref
            .watch(moodsProvider)
            .when(
              loading: () => const ShimmerPlaceholders.shelf(),
              error: (_, _) => ScreenMessage(
                'Could not load moods and genres.',
                retry: () => ref.invalidate(moodsProvider),
              ),
              data: (sections) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final section in sections) ...[
                    if (section.title.isNotEmpty &&
                        section.title != 'Moods & Genres')
                      SectionHeader(section.title),
                    LayoutBuilder(
                      builder: (context, size) => Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          for (final mood
                              in section.categories.toList()
                                ..shuffle(Random(_seed)))
                            SizedBox(
                              width: (size.maxWidth - 10) / 2,
                              child: _MoodTile(mood),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
      ],
    );
  }
}

class _MoodTile extends StatelessWidget {
  const _MoodTile(this.mood);
  final MoodCategory mood;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/mood', extra: mood),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(
                width: 5,
                color: mood.colorArgb == null
                    ? MeusicTheme.roseCrimson
                    : Color(mood.colorArgb!),
              ),
            ),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 68),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(mood.title, style: theme.textTheme.titleSmall),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
