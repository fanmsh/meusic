import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/meusic_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/track.dart';
import '../../providers/core_providers.dart';
import '../../providers/player_providers.dart';
import '../components/artwork_image.dart';
import '../components/glass_panel.dart';
import '../player/now_playing_screen.dart';

const meusicMiniPlayerHeight = 64.0;

class MiniPlayer extends ConsumerStatefulWidget {
  const MiniPlayer({
    super.key,
    required this.track,
    required this.onExpand,
    this.onDragStart,
    this.onDragUpdate,
    this.onDragEnd,
    this.onDragCancel,
  });
  final Track? track;
  final VoidCallback onExpand;
  final VoidCallback? onDragStart, onDragCancel;
  final ValueChanged<double>? onDragUpdate, onDragEnd;

  @override
  ConsumerState<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends ConsumerState<MiniPlayer> {
  double _horizontal = 0;

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final reduced =
        ref.watch(settingsProvider.select((s) => s.reducedMotion)) ||
        MediaQuery.disableAnimationsOf(context);
    final playing = ref.watch(playingProvider);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onTap: widget.onExpand,
      onHorizontalDragStart: (_) => _horizontal = 0,
      onHorizontalDragUpdate: (event) => _horizontal += event.delta.dx,
      onHorizontalDragEnd: (event) {
        final velocity = event.primaryVelocity ?? 0;
        if (_horizontal.abs() < 32 && velocity.abs() < 300) return;
        final next = (_horizontal.abs() >= 32 ? _horizontal : velocity) < 0;
        runPlayerCommand(
          context,
          ref,
          (handler) => next ? handler.skipToNext() : handler.skipToPrevious(),
          haptic: true,
        );
      },
      onVerticalDragStart: widget.onDragStart == null
          ? null
          : (_) => widget.onDragStart!(),
      onVerticalDragUpdate: widget.onDragUpdate == null
          ? null
          : (event) => widget.onDragUpdate!(event.delta.dy),
      onVerticalDragEnd: widget.onDragEnd == null
          ? null
          : (event) => widget.onDragEnd!(event.primaryVelocity ?? 0),
      onVerticalDragCancel: widget.onDragCancel,
      child: GlassPanel(
        radius: 22,
        child: SizedBox(
          height: meusicMiniPlayerHeight,
          child: Stack(
            children: [
              Positioned.fill(
                child: Material(
                  type: MaterialType.transparency,
                  child: Row(
                    children: [
                      const SizedBox(width: 10),
                      ArtworkImage(track: track, size: 44, radius: 8),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Semantics(
                          label: 'Expand Now Playing',
                          button: true,
                          child: AnimatedSwitcher(
                            duration: reduced
                                ? Duration.zero
                                : const Duration(milliseconds: 200),
                            layoutBuilder: (current, previous) => Stack(
                              alignment: AlignmentDirectional.centerStart,
                              children: [
                                for (final child in [...previous, ?current])
                                  ExcludeSemantics(
                                    key: child.key,
                                    excluding: child != current,
                                    child: child,
                                  ),
                              ],
                            ),
                            child: Column(
                              key: ValueKey(track?.id),
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  track?.title ?? 'Up Next',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                if (track != null)
                                  Text(
                                    MeusicFormatters.artistList(track.artists),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: playing ? 'Pause' : 'Play',
                        iconSize: 27,
                        icon: Icon(
                          playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                        ),
                        onPressed: () => runPlayerCommand(
                          context,
                          ref,
                          (h) => playing ? h.pause() : h.play(),
                          haptic: true,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Next track',
                        iconSize: 25,
                        icon: const Icon(Icons.skip_next_rounded),
                        onPressed: () => runPlayerCommand(
                          context,
                          ref,
                          (h) => h.skipToNext(),
                          haptic: true,
                        ),
                      ),
                      const SizedBox(width: 5),
                    ],
                  ),
                ),
              ),
              if (track != null)
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 0,
                  child: _Progress(track: track),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Progress extends ConsumerWidget {
  const _Progress({required this.track});
  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final duration =
        ref.watch(audioHandlerProvider).value?.duration?.inMilliseconds ??
        track.durationMs ??
        0;
    final position = ref.watch(positionProvider).value?.inMilliseconds ?? 0;
    return LinearProgressIndicator(
      minHeight: 2,
      value: duration <= 0 ? 0 : (position / duration).clamp(0, 1),
      color: MeusicTheme.activeHighlight(context),
      backgroundColor: MeusicTheme.glassDivider(context),
      borderRadius: BorderRadius.circular(4),
    );
  }
}
