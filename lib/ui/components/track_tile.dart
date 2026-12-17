import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/formatters.dart';
import '../../data/models/track.dart';
import '../../providers/core_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_providers.dart';
import 'artwork_image.dart';
import 'glass_panel.dart';
import 'track_context_sheet.dart';

class TrackTile extends ConsumerWidget {
  const TrackTile({
    super.key,
    required this.track,
    this.onTap,
    this.onMore,
    this.showMore = true,
    this.swipePlayNext = true,
    this.showAlbum = true,
    this.trailing,
    this.subtitle,
  });
  final Track track;
  final VoidCallback? onTap, onMore;
  final bool showMore, swipePlayNext, showAlbum;
  final Widget? trailing;
  final String? subtitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(
      currentTrackProvider.select((current) => current?.id == track.id),
    );
    final playing = active && ref.watch(playingProvider);
    final downloaded =
        track.source == TrackSource.offlineDownload ||
        ref.watch(isDownloadedProvider(track.id));
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(settingsProvider.select((s) => s.reducedMotion));
    final colors = Theme.of(context).colorScheme;
    final secondary =
        subtitle ??
        [
          MeusicFormatters.artistList(track.artists),
          if (showAlbum && track.album != null) track.album!.title,
        ].where((value) => value.isNotEmpty).join(' · ');
    final tile = ListTile(
      contentPadding: const EdgeInsetsDirectional.only(start: 14, end: 8),
      minTileHeight: 64,
      leading: Stack(
        alignment: Alignment.center,
        children: [
          ArtworkImage(track: track, size: 48, radius: 7),
          if (playing)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Center(child: _Equalizer(reduced: reduced)),
              ),
            ),
        ],
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: active ? colors.primary : null,
              ),
            ),
          ),
          if (track.isExplicit)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 6),
              child: Semantics(
                label: 'Explicit',
                excludeSemantics: true,
                child: Icon(
                  Icons.explicit,
                  size: 15,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
      subtitle: secondary.isEmpty
          ? null
          : Text(secondary, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: downloaded || showMore || trailing != null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (downloaded)
                  Icon(
                    Icons.check_circle,
                    size: 16,
                    color: colors.onSurfaceVariant,
                    semanticLabel: 'Downloaded',
                  ),
                if (showMore)
                  IconButton(
                    tooltip: 'Track options',
                    icon: const Icon(Icons.more_horiz),
                    onPressed:
                        onMore ??
                        () => showTrackContextSheet(context, ref, track),
                  ),
                ?trailing,
              ],
            )
          : null,
      onTap: onTap,
    );
    if (!swipePlayNext) return tile;
    return Dismissible(
      key: ValueKey(track.id),
      direction: DismissDirection.startToEnd,
      background: ColoredBox(
        color: colors.primary,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Icon(Icons.playlist_play, color: colors.onPrimary),
          ),
        ),
      ),
      confirmDismiss: (_) async {
        try {
          await (await ref.read(audioHandlerProvider.future)).playNext([track]);
          if (context.mounted) showMeusicMessage(context, 'Playing next');
        } catch (_) {
          if (context.mounted) {
            showMeusicMessage(context, 'Could not update the queue.');
          }
        }
        return false;
      },
      child: tile,
    );
  }
}

class _Equalizer extends StatefulWidget {
  const _Equalizer({required this.reduced});
  final bool reduced;

  @override
  State<_Equalizer> createState() => _EqualizerState();
}

class _EqualizerState extends State<_Equalizer>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 750),
  );

  @override
  Widget build(BuildContext context) {
    if (!widget.reduced && !_controller.isAnimating) _controller.repeat();
    if (widget.reduced && _controller.isAnimating) _controller.stop();
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, _) => Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: List.generate(
          3,
          (i) => Container(
            width: 2.5,
            height:
                4 +
                10 *
                    (.5 +
                        .5 *
                            math.sin(
                              (_controller.value + i * .27) * math.pi * 2,
                            )),
            margin: const EdgeInsets.symmetric(horizontal: 1),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
