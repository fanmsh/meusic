import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/meusic_theme.dart';
import '../../core/utils/meusic_haptics.dart';
import '../../providers/core_providers.dart';
import '../../providers/player_providers.dart';
import '../player/now_playing_screen.dart';
import 'floating_nav_bar.dart';
import 'mini_player.dart';

class MeusicShell extends ConsumerStatefulWidget {
  const MeusicShell({super.key, required this.navigationShell});
  final StatefulNavigationShell navigationShell;

  static double bottomClearance(
    BuildContext context, {
    required bool hasQueue,
  }) =>
      (hasQueue ? kMeusicBottomClearance : meusicNavHeight + 12) +
      MediaQuery.paddingOf(context).bottom;

  @override
  ConsumerState<MeusicShell> createState() => _MeusicShellState();
}

class _MeusicShellState extends ConsumerState<MeusicShell>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sheet;
  bool _dragging = false;
  bool _startedExpanded = false;
  bool _disableAnimations = false;

  bool get _reduced =>
      _disableAnimations || ref.read(settingsProvider).reducedMotion;

  @override
  void initState() {
    super.initState();
    _sheet = AnimationController(
      vsync: this,
      value: ref.read(playerExpandedProvider) ? 1 : 0,
    );
    ref.listenManual(playerExpandedProvider, (_, expanded) {
      if (!_dragging) _animateTo(expanded);
    });
    ref.listenManual(settingsProvider.select((s) => s.reducedMotion), (
      _,
      reduced,
    ) {
      if (reduced && !_dragging) _animateTo(ref.read(playerExpandedProvider));
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (_reduced && !_dragging) {
      _animateTo(ref.read(playerExpandedProvider));
    }
  }

  void _animateTo(bool expanded) {
    final target = expanded ? 1.0 : 0.0;
    if (_reduced) {
      _sheet.value = target;
    } else {
      _sheet.animateTo(
        target,
        duration: Duration(milliseconds: expanded ? 380 : 300),
        curve: expanded ? Curves.easeOutQuart : Curves.easeOutCubic,
      );
    }
  }

  void _setExpanded(bool expanded) {
    _dragging = false;
    if (ref.read(playerExpandedProvider) == expanded) {
      _animateTo(expanded);
    } else {
      ref.read(playerExpandedProvider.notifier).setExpanded(expanded);
    }
  }

  void _startDrag({required bool fromPlayer}) {
    _dragging = true;
    _startedExpanded = fromPlayer;
    _sheet.stop();
  }

  void _updateDrag(double dy, double sheetHeight) {
    if (_dragging && sheetHeight > 0) {
      _sheet.value = (_sheet.value - dy / sheetHeight).clamp(0.0, 1.0);
    }
  }

  void _endDrag(double velocity) {
    if (!_dragging) return;
    final expanded = _startedExpanded
        ? !(_sheet.value < 0.82 || velocity > 450)
        : _sheet.value > 0.20 || velocity < -350;
    if (expanded != _startedExpanded) meusicHaptic(ref);
    _setExpanded(expanded);
  }

  void _cancelDrag() {
    if (_dragging) _setExpanded(ref.read(playerExpandedProvider));
  }

  void _expand() {
    meusicHaptic(ref);
    _setExpanded(true);
  }

  void _dismiss() {
    meusicHaptic(ref);
    _setExpanded(false);
  }

  @override
  void dispose() {
    _sheet.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final expanded = ref.watch(playerExpandedProvider);
    final hasQueue = ref.watch(
      queueStateProvider.select(
        (queue) => queue.value?.entries.isNotEmpty ?? false,
      ),
    );
    final reduced =
        _disableAnimations ||
        ref.watch(settingsProvider.select((s) => s.reducedMotion));
    final media = MediaQuery.of(context);
    final clearance = MeusicShell.bottomClearance(context, hasQueue: hasQueue);
    final navigation = widget.navigationShell;
    ref.listen(playbackErrorsProvider, (_, value) {
      if (value.value case final error?) {
        final messenger = ScaffoldMessenger.of(context);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (messenger.mounted) {
            messenger.hideCurrentSnackBar();
            messenger.showSnackBar(SnackBar(content: Text(error)));
          }
        });
      }
    });

    return PopScope(
      canPop: !expanded,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && expanded) _dismiss();
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final height = constraints.maxHeight;
          void update(double dy) => _updateDrag(dy, height);
          final app = MediaQuery(
            data: media.copyWith(
              padding: media.padding.copyWith(bottom: clearance),
            ),
            child: navigation,
          );
          final floating = Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _MiniPlayerSlot(
                    hasQueue: hasQueue,
                    reduced: reduced,
                    onExpand: _expand,
                    onDragStart: () => _startDrag(fromPlayer: false),
                    onDragUpdate: update,
                    onDragEnd: _endDrag,
                    onDragCancel: _cancelDrag,
                  ),
                  FloatingNavBar(
                    index: navigation.currentIndex,
                    onSelected: (index) => navigation.goBranch(
                      index,
                      initialLocation: index == navigation.currentIndex,
                    ),
                  ),
                ],
              ),
            ),
          );
          final player = NowPlayingScreen(
            isOpen: expanded,
            onClose: _dismiss,
            onDragStart: () => _startDrag(fromPlayer: true),
            onDragUpdate: update,
            onDragEnd: _endDrag,
            onDragCancel: _cancelDrag,
          );
          return AnimatedBuilder(
            animation: _sheet,
            builder: (context, _) {
              final v = _sheet.value;
              final showPlayer = expanded || v > 0;
              final morph = v > .001;
              return ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ExcludeFocus(
                      excluding: showPlayer,
                      child: ExcludeSemantics(
                        excluding: showPlayer,
                        child: IgnorePointer(
                          ignoring: showPlayer,
                          child: Transform.scale(
                            scale: morph ? lerpDouble(1, .94, v)! : 1,
                            child: ClipRRect(
                              clipBehavior: morph ? Clip.antiAlias : Clip.none,
                              borderRadius: BorderRadius.vertical(
                                top: Radius.circular(lerpDouble(0, 18, v)!),
                              ),
                              child: Opacity(
                                opacity: morph ? lerpDouble(1, .86, v)! : 1,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    app,
                                    Positioned(
                                      left: 14,
                                      right: 14,
                                      bottom: media.padding.bottom + 10,
                                      child: Transform.translate(
                                        offset: Offset(0, 24 * v),
                                        child: Opacity(
                                          opacity: (1 - v * 2.2).clamp(
                                            0.0,
                                            1.0,
                                          ),
                                          child: floating,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (v > 0)
                      IgnorePointer(
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: .55 * v),
                        ),
                      ),
                    if (showPlayer)
                      Transform.translate(
                        offset: Offset(0, (1 - v) * height),
                        child: ClipRRect(
                          clipBehavior: v < .999 ? Clip.antiAlias : Clip.none,
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(lerpDouble(28, 0, v)!),
                          ),
                          child: player,
                        ),
                      ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _MiniPlayerSlot extends ConsumerWidget {
  const _MiniPlayerSlot({
    required this.hasQueue,
    required this.reduced,
    required this.onExpand,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
  });

  final bool hasQueue, reduced;
  final VoidCallback onExpand, onDragStart, onDragCancel;
  final ValueChanged<double> onDragUpdate, onDragEnd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = hasQueue ? ref.watch(currentTrackProvider) : null;
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 240);
    final switcher = AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => SlideTransition(
        position: animation.drive(
          Tween(begin: const Offset(0, .3), end: Offset.zero),
        ),
        child: FadeTransition(opacity: animation, child: child),
      ),
      layoutBuilder: (current, previous) => Stack(
        clipBehavior: Clip.none,
        children: [
          SizedBox(
            width: double.infinity,
            height: hasQueue ? meusicMiniPlayerHeight + 8 : 0,
          ),
          for (final child in [...previous, ?current])
            Positioned(
              key: child.key,
              left: 0,
              right: 0,
              bottom: 0,
              child: _SwitcherEntry(active: child == current, child: child),
            ),
        ],
      ),
      child: hasQueue
          ? Padding(
              key: const ValueKey('mini-player'),
              padding: const EdgeInsets.only(bottom: 8),
              child: MiniPlayer(
                track: track,
                onExpand: onExpand,
                onDragStart: onDragStart,
                onDragUpdate: onDragUpdate,
                onDragEnd: onDragEnd,
                onDragCancel: onDragCancel,
              ),
            )
          : const SizedBox(width: double.infinity, key: ValueKey('empty')),
    );
    // A zero-duration layout animation can dirty RenderAnimatedSize in layout.
    return reduced
        ? switcher
        : AnimatedSize(
            duration: duration,
            curve: Curves.easeOutCubic,
            alignment: Alignment.bottomCenter,
            child: switcher,
          );
  }
}

class _SwitcherEntry extends StatelessWidget {
  const _SwitcherEntry({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) => ExcludeFocus(
    excluding: !active,
    child: ExcludeSemantics(
      excluding: !active,
      child: IgnorePointer(ignoring: !active, child: child),
    ),
  );
}
