import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/constants/meusic_assets.dart';
import '../../../core/theme/meusic_theme.dart';
import '../../../data/models/catalog_models.dart';
import '../../../data/models/playlist_models.dart';
import '../../../providers/auth_providers.dart';
import '../../../providers/catalog_providers.dart';
import '../../../providers/core_providers.dart';
import '../../../providers/library_providers.dart';
import '../../../providers/room_providers.dart';
import '../../components/artwork_image.dart';
import '../../components/glass_panel.dart';
import '../../components/media_card.dart';
import '../../components/section_header.dart';
import '../../components/shimmer_placeholders.dart';
import '../screen_components.dart';

const _sections = {
  'quick': 'Quick Picks',
  'speed_dial': 'Speed Dial',
  'repeat': 'On Repeat',
  'rediscover': 'Rediscover',
  'catalog': 'YouTube Music',
};

String _shelfTitle(CatalogShelf shelf) =>
    shelf.title.toLowerCase().replaceAll(RegExp(r'[\s\u00a0]+'), ' ').trim();

bool _isQuick(CatalogShelf shelf) {
  final title = _shelfTitle(shelf);
  return const [
    'quick picks',
    'quick selection',
    'song mixes',
    'mixes de canciones',
    'mixes de titres',
    'mix di brani',
    'song-mixe',
    'mix de músicas',
    'миксы из треков',
    'トラックのミックス',
    '노래 믹스',
    '歌曲合辑',
    '歌曲合輯',
    'campuran lagu',
    'pilihan cepat',
  ].any(title.contains);
}

bool _isSpeedDial(CatalogShelf shelf) =>
    const {'listen again', 'speed dial'}.contains(_shelfTitle(shelf));

List<HomeSectionPref> _prefs(
  List<HomeSectionPref> saved,
  bool speedDialEnabled,
) {
  final prefs = saved.toList()
    ..sort((a, b) => a.position.compareTo(b.position));
  return {
    for (final entry in prefs)
      if (_sections.containsKey(entry.sectionId))
        entry.sectionId: entry.sectionId == 'speed_dial' && speedDialEnabled
            ? HomeSectionPref(
                sectionId: entry.sectionId,
                position: entry.position,
              )
            : entry,
    for (final id in _sections.keys)
      if (!prefs.any((entry) => entry.sectionId == id))
        id: HomeSectionPref(
          sectionId: id,
          position: _sections.keys.toList().indexOf(id),
          visible: id != 'speed_dial' || speedDialEnabled,
        ),
  }.values.toList();
}

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});
  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _pages = Continuations<CatalogShelf>();
  CatalogChip? _selectedChip;
  BrowsePage? _staleHome;

  FutureProvider<BrowsePage> _feed([String? token]) => switch (_selectedChip) {
    final chip? => browseProvider((
      id: chip.browseId,
      params: chip.params,
      continuation: token,
    )),
    null => homeProvider(token),
  };

  bool _isSelected(CatalogChip chip) {
    final current = _selectedChip;
    return current == null
        ? chip.selected
        : current.browseId == chip.browseId && current.params == chip.params;
  }

  void _select(CatalogChip chip) {
    setState(() {
      _selectedChip = _selectedChip != null && _isSelected(chip) ? null : chip;
      _pages.reset();
    });
  }

  late final _scroll = ScrollController()..addListener(_nearEnd);
  void _nearEnd() {
    final current = ref.read(_feed());
    if (current.isLoading ||
        current.isRefreshing ||
        (_staleHome != null && identical(current.value, _staleHome))) {
      return;
    }
    if (!_pages.failed &&
        nearEnd(_scroll) &&
        (_selectedChip != null ||
            ref
                .read(settingsProvider)
                .homeSections
                .every(
                  (pref) => pref.sectionId != 'catalog' || pref.visible,
                ))) {
      _more(current.value?.continuationToken);
    }
  }

  void _more(String? initial) {
    final startScope = ref.read(googleAuthProvider).scopeKey;
    _pages.load(
      initial,
      (token) async {
        final page = await fetchCatalog(ref, _feed(token));
        if (ref.read(googleAuthProvider).scopeKey != startScope) {
          return (const <CatalogShelf>[], null);
        }
        return (page.shelves, page.continuationToken);
      },
      () {
        if (mounted) setState(() {});
      },
    );
  }

  Future<void> _refresh() async {
    setState(_pages.reset);
    try {
      ref.read(catalogRepositoryProvider).value?.invalidateHome();
      final feed = _feed();
      ref.invalidate(feed);
      await fetchCatalog(ref, feed);
    } catch (_) {}
  }

  Future<void> _edit(List<HomeSectionPref> current) async {
    final result = await showMeusicSheet<List<HomeSectionPref>>(
      context,
      (_) => _EditHome(current),
    );
    if (mounted && result != null) {
      ref
          .read(settingsProvider.notifier)
          .update(
            (settings) => settings.copyWith(
              homeSections: result,
              speedDialEnabled: result
                  .firstWhere((pref) => pref.sectionId == 'speed_dial')
                  .visible,
            ),
          );
    }
  }

  @override
  void dispose() {
    _pages.reset();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final room = ref.watch(roomStateProvider).value;
    ref.listen<String>(googleAuthProvider.select((auth) => auth.scopeKey), (
      old,
      next,
    ) {
      if (old != null && old != next) {
        setState(() {
          _staleHome = ref.read(homeProvider(null)).value;
          _selectedChip = null;
          _pages.reset();
        });
      }
    });
    ref.listen(settingsProvider.select((s) => s.hideCategoryChips), (
      _,
      hidden,
    ) {
      if (hidden && _selectedChip != null) {
        setState(() {
          _selectedChip = null;
          _pages.reset();
        });
      }
    });
    final settings = ref.watch(settingsProvider);
    final prefs = _prefs(settings.homeSections, settings.speedDialEnabled);
    final unfiltered = ref.watch(homeProvider(null));
    final filtering = _selectedChip != null;
    final home = filtering ? ref.watch(_feed()) : unfiltered;
    if (_staleHome != null && !identical(home.value, _staleHome)) {
      _staleHome = null;
    }
    final stale = _staleHome != null && identical(home.value, _staleHome);
    final homePage = stale ? null : home.value;
    final unfilteredPage =
        _staleHome != null && identical(unfiltered.value, _staleHome)
        ? null
        : unfiltered.value;
    final chips = unfilteredPage?.chips ?? const [];
    final speedDialVisible =
        !filtering &&
        prefs.any((pref) => pref.sectionId == 'speed_dial' && pref.visible);
    final repeat = ref.watch(onRepeatTracksProvider).value ?? [];
    final rediscover = ref.watch(rediscoverTracksProvider).value ?? [];
    final shelves = [...?homePage?.shelves, ..._pages.items];
    final speedDial = <CatalogItem>[
      if (speedDialVisible)
        ...{
          for (final item
              in shelves.where(_isSpeedDial).expand((shelf) => shelf.items))
            item.id: item,
        }.values,
    ];
    final quick = shelves
        .where(_isQuick)
        .expand((shelf) => shelf.items)
        .toList();
    final picks = quick.isNotEmpty
        ? quick
        : <CatalogItem>[
            ...{
              for (final item
                  in shelves
                      .where(
                        (shelf) => !speedDialVisible || !_isSpeedDial(shelf),
                      )
                      .expand((shelf) => shelf.items))
                if (item.track != null) item.id: item,
            }.values.take(24),
          ];
    final catalog = shelves
        .where(
          (shelf) =>
              shelf.items.isNotEmpty &&
              (filtering ||
                  (!_isQuick(shelf) &&
                      !(speedDialVisible && _isSpeedDial(shelf)))),
        )
        .toList();
    final quickVisible = prefs.any(
      (pref) => pref.sectionId == 'quick' && pref.visible,
    );
    final firstPickSet = picks.take(4).map((item) => item.id).toSet();
    final pickIds = picks.map((item) => item.id).toSet();
    bool matchesPicks(List<CatalogItem> items, Set<String> ids) =>
        items.length == ids.length &&
        items.every((item) => item.track != null) &&
        ids.every(items.map((item) => item.id).toSet().contains);

    Iterable<CatalogShelf> catalogShelves() sync* {
      for (final shelf in catalog) {
        if (!filtering &&
            quickVisible &&
            quick.isEmpty &&
            picks.isNotEmpty &&
            (matchesPicks(shelf.items, pickIds) ||
                matchesPicks(shelf.items, firstPickSet))) {
          continue;
        }
        yield shelf;
      }
    }

    return MusicPage(
      'Home',
      controller: _scroll,
      onRefresh: _refresh,
      actions: [
        IconButton(
          tooltip: 'Me & U',
          onPressed: () => context.push('/me-and-u'),
          icon: Badge(
            isLabelVisible: room?.roomId.isNotEmpty ?? false,
            backgroundColor: MeusicTheme.roseCrimson,
            child: const Icon(Icons.people_outline),
          ),
        ),
        IconButton(
          tooltip: 'Edit Home',
          onPressed: () => _edit(prefs),
          icon: const Icon(Icons.tune),
        ),
        IconButton(
          tooltip: 'Settings',
          onPressed: () => context.push('/settings'),
          icon: const Icon(Icons.settings_outlined),
        ),
      ],
      children: [
        if (chips.isNotEmpty && !settings.hideCategoryChips)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final chip in chips)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: FilterChip(
                      label: Text(chip.title),
                      selected: _isSelected(chip),
                      showCheckmark: false,
                      shape: const StadiumBorder(),
                      side: BorderSide.none,
                      backgroundColor: Theme.of(context)
                          .colorScheme
                          .surfaceContainer,
                      selectedColor: Theme.of(context).colorScheme.primary,
                      labelStyle: _isSelected(chip)
                          ? TextStyle(
                              color: Theme.of(context).colorScheme.onPrimary,
                            )
                          : null,
                      onSelected: (_) => _select(chip),
                    ),
                  ),
              ],
            ),
          ),
        const SectionHeader('Quick Shortcuts'),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final (name, path, icon) in const [
              ('Favorites', 'favorites', Icons.favorite_outline),
              ('Downloads', 'downloads', Icons.download_outlined),
              ('Local Music', 'local', Icons.music_note_outlined),
              ('Recap', 'stats', Icons.bar_chart),
            ])
              ActionChip(
                avatar: Icon(icon, size: 18),
                label: Text(name),
                onPressed: () => context.push('/library/$path'),
              ),
          ],
        ),
        for (final pref
            in filtering
                ? const [HomeSectionPref(sectionId: 'catalog', position: 0)]
                : prefs.where((pref) => pref.visible))
          ...switch (pref.sectionId) {
            'quick' => [
              if (picks.isNotEmpty)
                _QuickPicks(picks)
              else if (home.isLoading) ...[
                const SectionHeader('Quick Picks'),
                const ShimmerPlaceholders.tracks(count: 4),
              ],
            ],
            'speed_dial' => [
              SpeedDialShelf(items: speedDial, quickPicks: picks),
            ],
            'repeat' => [CatalogCarousel(trackShelf('On Repeat', repeat))],
            'rediscover' => [
              CatalogCarousel(trackShelf('Rediscover', rediscover)),
            ],
            'catalog' => [
              if (home.hasError && homePage == null) ...[
                MediaCard(
                  title: 'Meusic',
                  subtitle: 'Me & U & Music',
                  artworkUrl: MeusicAssets.heroBanner,
                  style: MediaCardStyle.editorial,
                  onTap: () => context.push('/me-and-u'),
                ),
                ScreenMessage(
                  'YouTube Music is unavailable. Your library is still here.',
                  retry: _refresh,
                ),
              ] else if (home.isLoading && homePage == null)
                const ShimmerPlaceholders.shelf()
              else ...[
                for (final shelf in catalogShelves()) CatalogCarousel(shelf),
                if (shelves.isEmpty)
                  const ScreenMessage('No recommendations yet.'),
                _pages.footer(
                  homePage?.continuationToken,
                  () => _more(homePage?.continuationToken),
                ),
              ],
            ],
            _ => <Widget>[],
          },
      ],
    );
  }
}

class SpeedDialShelf extends ConsumerWidget {
  const SpeedDialShelf({
    super.key,
    required this.items,
    required this.quickPicks,
  });

  final List<CatalogItem> items, quickPicks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = items.isEmpty
        ? ref.watch(listeningHistoryProvider).value ?? const []
        : const <ListenEvent>[];
    final fallback = <String, CatalogItem>{};
    if (items.isEmpty) {
      for (final item in [
        ...trackShelf('', history.map((event) => event.track).toList()).items,
        ...quickPicks,
      ]) {
        fallback.putIfAbsent(item.id, () => item);
      }
    }
    final tiles = items.isEmpty ? fallback.values : items;
    if (tiles.isEmpty) return const SizedBox.shrink();

    return Column(
      children: [
        const SectionHeader('Speed Dial'),
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = 8.0;
            final columns = math.max(
              3,
              ((constraints.maxWidth + gap) / 140).floor(),
            );
            final size = math.min(
              132.0,
              (constraints.maxWidth - gap * (columns - 1)) / columns,
            );
            return Align(
              alignment: AlignmentDirectional.centerStart,
              child: Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final item in tiles.take(columns * 3))
                    SizedBox.square(
                      dimension: size,
                      child: Material(
                        borderRadius: BorderRadius.circular(12),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => openCatalogItem(context, ref, item),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ArtworkImage(source: item.artworkUrl),
                              const DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      Colors.black87,
                                    ],
                                  ),
                                ),
                              ),
                              PositionedDirectional(
                                start: 8,
                                end: 8,
                                bottom: 8,
                                child: Text(
                                  item.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.labelMedium
                                      ?.copyWith(color: Colors.white),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _QuickPicks extends ConsumerWidget {
  const _QuickPicks(this.items);
  final List<CatalogItem> items;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    children: [
      const SectionHeader('Quick Picks'),
      SizedBox(
        height: 240,
        child: PageView.builder(
          padEnds: false,
          itemCount: (items.length + 3) ~/ 4,
          itemBuilder: (_, index) => Column(
            children: [
              for (final item in items.skip(index * 4).take(4))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: SizedBox(
                    height: 54,
                    child: MediaCard(
                      title: item.title,
                      subtitle: item.subtitle,
                      artworkUrl: item.artworkUrl,
                      style: MediaCardStyle.quickPick,
                      onTap: () => openCatalogItem(context, ref, item),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ],
  );
}

class _EditHome extends StatefulWidget {
  const _EditHome(this.original);
  final List<HomeSectionPref> original;
  @override
  State<_EditHome> createState() => _EditHomeState();
}

class _EditHomeState extends State<_EditHome> {
  late final _items = widget.original.toList();
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      ListTile(
        title: const Text('Edit Home'),
        subtitle: const Text('Quick Shortcuts stay pinned.'),
        trailing: TextButton(
          onPressed: () => Navigator.pop(context, [
            for (final (index, item) in _items.indexed)
              HomeSectionPref(
                sectionId: item.sectionId,
                position: index,
                visible: item.visible,
              ),
          ]),
          child: const Text('Done'),
        ),
      ),
      Flexible(
        child: ReorderableListView.builder(
          shrinkWrap: true,
          buildDefaultDragHandles: false,
          itemCount: _items.length,
          onReorderItem: (old, index) =>
              setState(() => _items.insert(index, _items.removeAt(old))),
          itemBuilder: (_, index) {
            final item = _items[index];
            return Row(
              key: ValueKey(item.sectionId),
              children: [
                Expanded(
                  child: SwitchListTile(
                    title: Text(_sections[item.sectionId]!),
                    value: item.visible,
                    onChanged: (visible) => setState(
                      () => _items[index] = HomeSectionPref(
                        sectionId: item.sectionId,
                        position: index,
                        visible: visible,
                      ),
                    ),
                  ),
                ),
                ReorderableDragStartListener(
                  index: index,
                  child: const Padding(
                    padding: EdgeInsets.all(12),
                    child: Icon(Icons.drag_handle),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ],
  );
}
