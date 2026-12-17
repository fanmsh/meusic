import 'dart:ui' show ImageFilter, lerpDouble;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/meusic_theme.dart';
import '../../core/utils/result.dart';
import '../../data/models/catalog_models.dart';
import '../../data/models/track.dart';
import '../../providers/catalog_providers.dart';
import '../../providers/core_providers.dart';
import '../../providers/library_providers.dart';
import '../components/artwork_image.dart';
import '../components/media_card.dart';
import '../components/section_header.dart';
import '../components/track_tile.dart';
import '../player/now_playing_screen.dart';

class MusicPage extends StatelessWidget {
  const MusicPage(
    this.title, {
    super.key,
    this.actions,
    this.slivers = const [],
    this.children = const [],
    this.onRefresh,
    this.controller,
    this.header,
    this.headerHeight = 116,
    this.tint,
  });
  final String title;
  final List<Widget>? actions;
  final List<Widget> children, slivers;
  final Future<void> Function()? onRefresh;
  final ScrollController? controller;
  final Widget? header;
  final double headerHeight;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    // In a shell branch the inherited inset already includes both floating bars.
    final padding = MediaQuery.paddingOf(context);
    final router = GoRouter.maybeOf(context);
    final path = router == null ? null : GoRouterState.of(context).uri.path;
    final back =
        router != null &&
            !router.canPop() &&
            !const {
              '/home',
              '/explore',
              '/radio',
              '/library',
              '/search',
            }.contains(path)
        ? BackButton(onPressed: () => router.go('/home'))
        : null;
    final scroll = CustomScrollView(
      controller: controller,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        _MeusicSliverHeader(
          title: title,
          back: back,
          actions: actions,
          header: header,
          headerHeight: headerHeight,
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            padding.left + 20,
            10,
            padding.right + 20,
            0,
          ),
          sliver: SliverList.list(children: children),
        ),
        SliverPadding(
          padding: EdgeInsets.only(
            left: padding.left + 20,
            right: padding.right + 20,
          ),
          sliver: SliverMainAxisGroup(slivers: slivers),
        ),
        SliverToBoxAdapter(child: SizedBox(height: padding.bottom + 24)),
      ],
    );
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: tint == null
              ? null
              : LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.center,
                  colors: [tint!, Theme.of(context).scaffoldBackgroundColor],
                ),
        ),
        child: onRefresh == null
            ? scroll
            : RefreshIndicator(onRefresh: onRefresh!, child: scroll),
      ),
    );
  }
}

class _MeusicSliverHeader extends ConsumerWidget {
  const _MeusicSliverHeader({
    required this.title,
    required this.back,
    required this.actions,
    required this.header,
    required this.headerHeight,
  });

  final String title;
  final Widget? back, header;
  final List<Widget>? actions;
  final double headerHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final glass = ref.watch(settingsProvider.select((s) => s.glassEnabled));
    final theme = Theme.of(context);
    final surfaces = theme.extension<MeusicSurfaces>();
    final canPopRoute = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    final resolvedLeading = back ?? (canPopRoute ? const BackButton() : null);
    final hasLeading = resolvedLeading != null;
    final hero = header != null;
    final expandedHeight = hero ? headerHeight : 112.0;
    final padding = MediaQuery.paddingOf(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final startSafe = rtl ? padding.right : padding.left;
    final endSafe = rtl ? padding.left : padding.right;
    final actionCount = actions?.length ?? 0;
    final collapsedEnd = actionCount == 0
        ? 20.0
        : (actionCount * 48.0 + 12.0).clamp(20.0, 180.0);

    return SliverAppBar(
      pinned: true,
      floating: false,
      snap: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      backgroundColor: Colors.transparent,
      automaticallyImplyLeading: false,
      automaticallyImplyActions: false,
      excludeHeaderSemantics: true,
      leading: resolvedLeading,
      actions: actions,
      foregroundColor: hero ? Colors.white : null,
      toolbarHeight: 56,
      expandedHeight: expandedHeight,
      flexibleSpace: LayoutBuilder(
        builder: (context, constraints) {
          final settings = context
              .dependOnInheritedWidgetOfExactType<FlexibleSpaceBarSettings>();
          final max = settings?.maxExtent ?? expandedHeight + padding.top;
          final min = settings?.minExtent ?? 56 + padding.top;
          final current = settings?.currentExtent ?? constraints.maxHeight;
          final delta = max - min;
          final rawT = delta <= 0
              ? 1.0
              : ((max - current) / delta).clamp(0.0, 1.0);
          final horizontalT = Curves.easeInOut.transform(rawT);
          final barOpacity = ((rawT - .55) / .45).clamp(0.0, 1.0);
          final tint = glass
              ? surfaces?.glass ??
                    theme.scaffoldBackgroundColor.withValues(alpha: .88)
              : theme.scaffoldBackgroundColor;
          final border = surfaces?.glassBorder ?? theme.dividerColor;
          final divider = DecoratedBox(
            decoration: BoxDecoration(
              color: hero
                  ? Colors.transparent
                  : tint.withValues(alpha: tint.a * barOpacity),
              border: Border(
                bottom: BorderSide(
                  color: border.withValues(alpha: border.a * barOpacity),
                  width: .5,
                ),
              ),
            ),
          );

          return Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              if (hero)
                Positioned.fill(
                  child: ClipRect(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          top: -24 * rawT,
                          height: max,
                          child: header!,
                        ),
                        ColoredBox(
                          color: Colors.black.withValues(alpha: .88 * rawT),
                        ),
                        divider,
                      ],
                    ),
                  ),
                )
              else if (barOpacity > 0)
                Positioned.fill(
                  child: glass && barOpacity > .02
                      ? ClipRect(
                          child: BackdropFilter(
                            filter: ImageFilter.blur(
                              sigmaX: (surfaces?.blurSigma ?? 22) * barOpacity,
                              sigmaY: (surfaces?.blurSigma ?? 22) * barOpacity,
                            ),
                            child: divider,
                          ),
                        )
                      : divider,
                ),
              PositionedDirectional(
                start:
                    lerpDouble(20, hasLeading ? 56 : 20, horizontalT)! +
                    startSafe,
                end: lerpDouble(20, collapsedEnd, horizontalT)! + endSafe,
                bottom: lerpDouble(hero ? 14 : 10, 0, rawT)!,
                height: lerpDouble(hero ? 42 : 44, 56, rawT)!,
                child: IgnorePointer(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Semantics(
                      header: true,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: hero
                              ? Colors.white
                              : theme.colorScheme.onSurface,
                          fontSize: lerpDouble(hero ? 32 : 34, 18, rawT),
                          fontWeight: FontWeight.lerp(
                            FontWeight.w800,
                            FontWeight.w700,
                            rawT,
                          ),
                          letterSpacing: lerpDouble(-.75, -.2, rawT),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

void openLocalPlaylist(BuildContext context, String id) =>
    context.push(detailPath('playlist/local', id));

String detailPath(String base, String id) =>
    '/$base/${Uri.encodeComponent(id)}';

Future<void> reportAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (error) {
    if (context.mounted) {
      notice(
        context,
        error is MeusicFailure
            ? error.message
            : 'Could not complete that action. Please try again.',
      );
    }
  }
}

void notice(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<void> scanDevice(BuildContext context, WidgetRef ref) =>
    reportAction(context, () async {
      final results = catalogValue(
        await ref.read(libraryActionsProvider).scanLocal(),
      );
      if (context.mounted) {
        notice(
          context,
          results.isEmpty
              ? 'No music files found on this device.'
              : 'Found ${results.length} tracks.',
        );
      }
    });

void playTracks(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks, {
  int index = 0,
  bool shuffle = false,
  bool toggleIfCurrent = false,
}) {
  if (index < 0 || index >= tracks.length) return;
  final queue = shuffle ? (tracks.toList()..shuffle()) : tracks;
  runPlayerCommand(context, ref, (handler) {
    if (toggleIfCurrent &&
        !shuffle &&
        handler.queueState.currentEntry?.track.id == queue[index].id) {
      return handler.playbackState.value.playing
          ? handler.pause()
          : handler.play();
    }
    return handler.setQueueAndPlay(queue, index: index);
  }, haptic: true);
}

/// Holds a one-shot catalog request alive until its network response completes.
Future<T> fetchCatalog<T>(WidgetRef ref, FutureProvider<T> provider) async {
  final subscription = ref.listenManual(provider.future, (_, _) {});
  try {
    return await subscription.read();
  } finally {
    subscription.close();
  }
}

Future<void> startRadio(
  BuildContext context,
  WidgetRef ref,
  Track seed, {
  String? playlist,
}) => reportAction(context, () async {
  final page = await fetchCatalog(
    ref,
    radioProvider((id: seed.id, playlist: playlist, continuation: null)),
  );
  final tracks = {
    for (final item in page.shelves.expand((shelf) => shelf.items))
      if (item.track != null) item.track!.id: item.track!,
  };
  if (tracks.isEmpty) {
    throw const UnavailableFailure('No radio tracks found for this station.');
  }
  if (context.mounted) playTracks(context, ref, tracks.values.toList());
});

Future<void> downloadTracks(
  BuildContext context,
  WidgetRef ref,
  Iterable<Track> tracks,
) => reportAction(context, () async {
  final actions = ref.read(libraryActionsProvider);
  final eligible = tracks
      .where((track) => track.source == TrackSource.ytMusic)
      .toSet();
  if (eligible.isEmpty) return;
  var saved = 0;
  for (final track in eligible) {
    if (await actions.downloadTrack(track) is Success) saved++;
  }
  if (context.mounted) {
    notice(context, 'Downloaded $saved of ${eligible.length} tracks.');
  }
});

String storageLabel(int bytes) => bytes >= 1024 * 1024
    ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB'
    : bytes >= 1024
    ? '${(bytes / 1024).toStringAsFixed(1)} KB'
    : '$bytes B';

Widget playPills(
  VoidCallback? play,
  VoidCallback? secondary, {
  String label = 'Shuffle',
  IconData icon = Icons.shuffle_rounded,
}) => Row(
  children: [
    Expanded(
      child: FilledButton.icon(
        onPressed: play,
        icon: const Icon(Icons.play_arrow_rounded),
        label: const Text('Play'),
      ),
    ),
    const SizedBox(width: 10),
    Expanded(
      child: FilledButton.tonalIcon(
        onPressed: secondary,
        icon: Icon(icon),
        label: Text(label),
      ),
    ),
  ],
);

class ScreenMessage extends StatelessWidget {
  const ScreenMessage(this.message, {super.key, this.retry});
  final String message;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(message, style: Theme.of(context).textTheme.bodyMedium),
        if (retry != null)
          TextButton(onPressed: retry, child: const Text('Retry')),
      ],
    ),
  );
}

void openCatalogItem(BuildContext context, WidgetRef ref, CatalogItem item) {
  final id = item.browseId ?? item.id;
  switch (item.kind) {
    case CatalogItemKind.track || CatalogItemKind.video:
      if (item.track case final track?) {
        playTracks(context, ref, [track], toggleIfCurrent: true);
      }
    case CatalogItemKind.artist:
      context.push(detailPath('artist', id));
    case CatalogItemKind.album:
      context.push(detailPath('album', id));
    case CatalogItemKind.playlist:
      context.push(detailPath('playlist/remote', id));
    case CatalogItemKind.mood:
      context.push(
        '/mood',
        extra: MoodCategory(
          title: item.title,
          browseId: id,
          params: item.params,
        ),
      );
  }
}

class CatalogCarousel extends ConsumerWidget {
  const CatalogCarousel(
    this.shelf, {
    super.key,
    this.title,
    this.editorial = false,
  });
  final CatalogShelf shelf;
  final String? title;
  final bool editorial;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (shelf.items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(title ?? shelf.title),
        if (shelf.subtitle case final subtitle?)
          Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
        SizedBox(
          height: editorial ? 158 : 190,
          child: ListView.separated(
            primary: false,
            scrollDirection: Axis.horizontal,
            itemCount: shelf.items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, index) {
              final item = shelf.items[index];
              return SizedBox(
                width: editorial ? 245 : 132,
                child: MediaCard(
                  title: item.title,
                  subtitle: item.subtitle,
                  artworkUrl: item.artworkUrl,
                  style: editorial
                      ? MediaCardStyle.editorial
                      : item.kind == CatalogItemKind.artist
                      ? MediaCardStyle.artist
                      : MediaCardStyle.square,
                  onTap: () => openCatalogItem(context, ref, item),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

CatalogShelf trackShelf(String title, Iterable<Track> tracks) => CatalogShelf(
  title: title,
  items: tracks.map(
    (track) => CatalogItem(
      id: track.id,
      kind: CatalogItemKind.track,
      title: track.title,
      subtitle: track.artists.map((artist) => artist.name).join(', '),
      artworkUrl: ArtworkImage.sourceFor(track),
      track: track,
    ),
  ),
);

class TrackRows extends ConsumerWidget {
  const TrackRows(this.tracks, {super.key, this.numbered = false});
  final List<Track> tracks;
  final bool numbered;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    children: [
      for (final (index, track) in tracks.indexed)
        Row(
          children: [
            if (numbered)
              SizedBox(
                width: 28,
                child: Text('${index + 1}', textAlign: TextAlign.center),
              ),
            Expanded(
              child: TrackTile(
                track: track,
                onTap: () => playTracks(
                  context,
                  ref,
                  tracks,
                  index: index,
                  toggleIfCurrent: true,
                ),
              ),
            ),
          ],
        ),
    ],
  );
}

/// Keeps the original provider data visible if a continuation fails.
class Continuations<T> {
  final items = <T>[];
  final _consumed = <String>{};
  String? _next;
  bool busy = false;
  Object? error;
  bool get failed => error != null;
  int _epoch = 0;
  String? token(String? initial) => _consumed.isEmpty ? initial : _next;

  void reset() {
    _epoch++;
    items.clear();
    _consumed.clear();
    _next = null;
    busy = false;
    error = null;
  }

  Future<void> load(
    String? initial,
    Future<(Iterable<T>, String?)> Function(String) fetch,
    VoidCallback update,
  ) async {
    final cursor = token(initial);
    if (busy || cursor == null) return;
    final epoch = _epoch;
    busy = true;
    error = null;
    update();
    try {
      final (page, next) = await fetch(cursor);
      if (epoch != _epoch) return;
      items.addAll(page);
      _consumed.add(cursor);
      _next = _consumed.contains(next) ? null : next;
    } catch (failure) {
      if (epoch == _epoch) error = failure;
    } finally {
      if (epoch == _epoch) {
        busy = false;
        update();
      }
    }
  }

  Widget footer(String? initial, VoidCallback load) {
    if (busy) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (token(initial) == null) return const SizedBox.shrink();
    if (failed) {
      return ScreenMessage('Could not load more results.', retry: load);
    }
    return Center(
      child: TextButton(onPressed: load, child: const Text('Load More')),
    );
  }
}

bool nearEnd(ScrollController scroll) =>
    scroll.hasClients && scroll.position.extentAfter < 400;
