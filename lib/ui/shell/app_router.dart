import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models/catalog_models.dart';
import '../../providers/core_providers.dart';
import '../screens/detail/album_screen.dart';
import '../screens/detail/artist_screen.dart';
import '../screens/explore/explore_screen.dart';
import '../screens/explore/mood_category_screen.dart';
import '../screens/home/home_screen.dart';
import '../screens/library/library_screen.dart';
import '../screens/library/playlist_detail_screen.dart';
import '../screens/library/stats_screen.dart';
import '../screens/radio/radio_screen.dart';
import '../screens/room/me_and_u_screen.dart';
import '../screens/search/search_screen.dart';
import '../screens/settings/equalizer_screen.dart';
import '../screens/settings/settings_screen.dart';
import 'meusic_shell.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final root = GlobalKey<NavigatorState>(debugLabel: 'Meusic root');
  Page<void> transition(
    BuildContext context,
    GoRouterState state,
    Widget child,
    _TransitionStyle style,
  ) {
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        ref.read(settingsProvider).reducedMotion;
    final modal = style == _TransitionStyle.modal;
    return CustomTransitionPage<void>(
      key: state.pageKey,
      child: child,
      transitionDuration: reduced
          ? Duration.zero
          : Duration(milliseconds: modal ? 300 : 320),
      reverseTransitionDuration: reduced
          ? Duration.zero
          : Duration(milliseconds: modal ? 240 : 260),
      transitionsBuilder: (context, animation, secondary, child) {
        if (MediaQuery.disableAnimationsOf(context) ||
            ref.read(settingsProvider).reducedMotion) {
          return child;
        }
        return _RouteMotion(
          animation: animation,
          modal: modal,
          secondary: secondary,
          child: child,
        );
      },
    );
  }

  GoRoute page(
    String path,
    Widget widget, {
    List<RouteBase> routes = const [],
    _TransitionStyle? style,
  }) => GoRoute(
    path: path,
    routes: routes,
    pageBuilder: (context, state) => style == null
        ? NoTransitionPage<void>(
            key: state.pageKey,
            child: routes.isEmpty ? widget : _ParallaxUnderlay(child: widget),
          )
        : transition(context, state, widget, style),
  );
  GoRoute detail(String path, Widget Function(String id) screen) => GoRoute(
    path: path,
    pageBuilder: (context, state) => transition(
      context,
      state,
      screen(state.pathParameters['id']!),
      _TransitionStyle.slide,
    ),
  );

  final router = GoRouter(
    navigatorKey: root,
    initialLocation: '/home',
    routes: [
      GoRoute(path: '/', redirect: (_, _) => '/home'),
      StatefulShellRoute(
        builder: (_, _, navigationShell) => _ParallaxUnderlay(
          child: MeusicShell(navigationShell: navigationShell),
        ),
        navigatorContainerBuilder: (_, shell, children) =>
            _AnimatedBranchContainer(
              currentIndex: shell.currentIndex,
              children: children,
            ),
        branches: [
          StatefulShellBranch(routes: [page('/home', const HomeScreen())]),
          StatefulShellBranch(
            routes: [page('/explore', const ExploreScreen())],
          ),
          StatefulShellBranch(routes: [page('/radio', const RadioScreen())]),
          StatefulShellBranch(
            routes: [
              page(
                '/library',
                const LibraryScreen(),
                routes: [
                  page(
                    'favorites',
                    const PlaylistDetailScreen(CollectionKind.favorites),
                    style: _TransitionStyle.slide,
                  ),
                  page(
                    'downloads',
                    const PlaylistDetailScreen(CollectionKind.downloads),
                    style: _TransitionStyle.slide,
                  ),
                  page(
                    'local',
                    const PlaylistDetailScreen(CollectionKind.localMusic),
                    style: _TransitionStyle.slide,
                  ),
                  page(
                    'stats',
                    const StatsScreen(),
                    style: _TransitionStyle.slide,
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(routes: [page('/search', const SearchScreen())]),
        ],
      ),
      detail('/artist/:id', (id) => ArtistScreen(id: id)),
      detail('/album/:id', (id) => AlbumScreen(id: id)),
      detail(
        '/playlist/remote/:id',
        (id) => PlaylistDetailScreen(
          CollectionKind.remote,
          key: ValueKey(id),
          id: id,
        ),
      ),
      detail(
        '/playlist/youtube/:id',
        (id) => PlaylistDetailScreen(
          CollectionKind.youtubeAccount,
          key: ValueKey('yt-$id'),
          id: id,
        ),
      ),
      detail(
        '/playlist/local/:id',
        (id) => PlaylistDetailScreen(
          CollectionKind.user,
          key: ValueKey(id),
          id: id,
        ),
      ),
      GoRoute(
        path: '/mood',
        pageBuilder: (context, state) {
          final query = state.uri.queryParameters;
          final mood = switch (state.extra) {
            final MoodCategory category => category,
            _ => MoodCategory(
              title: query['title'] ?? 'Moods',
              browseId: query['browseId'] ?? '',
              params: query['params'],
              colorArgb: _color(query['color']),
            ),
          };
          return transition(
            context,
            state,
            MoodCategoryScreen(
              key: ValueKey((mood.browseId, mood.params)),
              mood: mood,
            ),
            _TransitionStyle.slide,
          );
        },
      ),
      page('/me-and-u', const MeAndUScreen(), style: _TransitionStyle.modal),
      page('/settings', const SettingsScreen(), style: _TransitionStyle.modal),
      page(
        '/settings/equalizer',
        const EqualizerScreen(),
        style: _TransitionStyle.modal,
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(title: const Text('Page not found')),
      body: Center(
        child: TextButton(
          onPressed: () => context.go('/home'),
          child: const Text('Return Home'),
        ),
      ),
    ),
  );
  ref.onDispose(router.dispose);
  return router;
});

enum _TransitionStyle { slide, modal }

class _RouteMotion extends StatefulWidget {
  const _RouteMotion({
    required this.animation,
    required this.secondary,
    required this.modal,
    required this.child,
  });

  final Animation<double> animation, secondary;
  final bool modal;
  final Widget child;

  @override
  State<_RouteMotion> createState() => _RouteMotionState();
}

class _RouteMotionState extends State<_RouteMotion> {
  late CurvedAnimation _motion = _curve();

  CurvedAnimation _curve() => CurvedAnimation(
    parent: widget.animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void didUpdateWidget(_RouteMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      _motion.dispose();
      _motion = _curve();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final modal = widget.modal;
    final incoming = SlideTransition(
      position: _motion.drive(
        Tween(
          begin: modal ? const Offset(0, .08) : const Offset(.18, 0),
          end: Offset.zero,
        ),
      ),
      child: FadeTransition(
        opacity: modal
            ? _motion
            : widget.animation.drive(
                CurveTween(
                  curve: const Interval(0, .72, curve: Curves.easeOut),
                ),
              ),
        child: modal
            ? ScaleTransition(
                scale: _motion.drive(Tween(begin: .97, end: 1.0)),
                child: widget.child,
              )
            : widget.child,
      ),
    );
    if (modal) return incoming;
    return _ParallaxUnderlay(animation: widget.secondary, child: incoming);
  }
}

// A root page has no entrance animation, but can still move under a pushed route.
class _ParallaxUnderlay extends ConsumerWidget {
  const _ParallaxUnderlay({this.animation, required this.child});

  final Animation<double>? animation;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final secondary = animation ?? ModalRoute.of(context)?.secondaryAnimation;
    final reduced =
        ref.watch(settingsProvider.select((s) => s.reducedMotion)) ||
        MediaQuery.disableAnimationsOf(context);
    if (secondary == null || reduced) return child;
    final under = secondary.drive(CurveTween(curve: Curves.easeOutCubic));
    return SlideTransition(
      position: under.drive(
        Tween(begin: Offset.zero, end: const Offset(-.07, 0)),
      ),
      child: FadeTransition(
        opacity: under.drive(Tween(begin: 1.0, end: .92)),
        child: child,
      ),
    );
  }
}

class _AnimatedBranchContainer extends ConsumerStatefulWidget {
  const _AnimatedBranchContainer({
    required this.currentIndex,
    required this.children,
  });

  final int currentIndex;
  final List<Widget> children;

  @override
  ConsumerState<_AnimatedBranchContainer> createState() =>
      _AnimatedBranchContainerState();
}

class _AnimatedBranchContainerState
    extends ConsumerState<_AnimatedBranchContainer>
    with SingleTickerProviderStateMixin {
  late final _controller =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 260),
        value: 1,
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed && _previousIndex != null) {
          setState(() => _previousIndex = null);
        }
      });

  int? _previousIndex;
  double _direction = 1;
  bool _reduced = false;

  @override
  void didUpdateWidget(_AnimatedBranchContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.currentIndex == oldWidget.currentIndex || _reduced) return;
    _previousIndex = oldWidget.currentIndex;
    _direction = widget.currentIndex > oldWidget.currentIndex ? 1 : -1;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appReduced = ref.watch(
      settingsProvider.select((s) => s.reducedMotion),
    );
    _reduced = appReduced || MediaQuery.disableAnimationsOf(context);
    if (_reduced && _previousIndex != null) {
      _controller.stop();
      _previousIndex = null;
    }
    final motion = _controller.drive(CurveTween(curve: Curves.easeOutCubic));
    final incoming = _controller.isAnimating && _previousIndex != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final (i, branch) in widget.children.indexed)
          Offstage(
            key: ValueKey(i),
            offstage: i != widget.currentIndex && i != _previousIndex,
            child: ExcludeFocus(
              excluding: i != widget.currentIndex,
              child: IgnorePointer(
                ignoring: i != widget.currentIndex,
                child: ExcludeSemantics(
                  excluding: i != widget.currentIndex,
                  child: FadeTransition(
                    opacity: !incoming
                        ? const AlwaysStoppedAnimation(1.0)
                        : i == widget.currentIndex
                        ? motion
                        : ReverseAnimation(motion),
                    child: SlideTransition(
                      position: incoming
                          ? motion.drive(
                              i == widget.currentIndex
                                  ? Tween(
                                      begin: Offset(_direction * .035, 0),
                                      end: Offset.zero,
                                    )
                                  : Tween(
                                      begin: Offset.zero,
                                      end: Offset(-_direction * .025, 0),
                                    ),
                            )
                          : const AlwaysStoppedAnimation(Offset.zero),
                      child: ScaleTransition(
                        scale: incoming && i == widget.currentIndex
                            ? motion.drive(Tween(begin: .985, end: 1.0))
                            : const AlwaysStoppedAnimation(1.0),
                        child: TickerMode(
                          enabled: i == widget.currentIndex,
                          child: KeyedSubtree(key: ValueKey(i), child: branch),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

int? _color(String? value) {
  if (value == null) return null;
  if (value.startsWith('#')) {
    final hex = value.substring(1);
    return int.tryParse(hex.length == 6 ? 'ff$hex' : hex, radix: 16);
  }
  return int.tryParse(value);
}
