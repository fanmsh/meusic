import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../audio/meusic_audio_handler.dart';
import '../../core/theme/artwork_palette.dart';
import '../../core/theme/meusic_theme.dart';
import '../../core/utils/audio_effects.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/meusic_haptics.dart';
import '../../core/utils/window_keep_awake.dart';
import '../../data/models/lyrics_models.dart';
import '../../data/models/queue_models.dart';
import '../../data/models/track.dart';
import '../../providers/core_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/lyrics_providers.dart';
import '../../providers/player_providers.dart';
import '../components/artwork_image.dart';
import '../components/glass_panel.dart';
import '../components/track_context_sheet.dart';
import 'dynamic_mesh_background.dart';
import 'lyrics_view.dart';
import 'queue_view.dart';
import 'sheet_pull_down.dart';

enum _PlayerMode { player, lyrics, queue }

class NowPlayingScreen extends ConsumerStatefulWidget {
  const NowPlayingScreen({
    super.key,
    required this.onClose,
    this.isOpen = true,
    this.onDragStart,
    this.onDragUpdate,
    this.onDragEnd,
    this.onDragCancel,
  });
  final VoidCallback onClose;
  final bool isOpen;
  final VoidCallback? onDragStart, onDragCancel;
  final ValueChanged<double>? onDragUpdate, onDragEnd;

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen> {
  _PlayerMode _mode = _PlayerMode.player;
  bool _keepAwake = false;
  double _standaloneDrag = 0;

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      settingsProvider.select((s) => s.keepScreenOn),
      (_, enabled) => _setKeepAwake(widget.isOpen && enabled),
      fireImmediately: true,
    );
  }

  @override
  void didUpdateWidget(NowPlayingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isOpen != oldWidget.isOpen) {
      _setKeepAwake(widget.isOpen && ref.read(settingsProvider).keepScreenOn);
    }
  }

  void _setKeepAwake(bool enabled) {
    if (_keepAwake == enabled) return;
    _keepAwake = enabled;
    unawaited(setWindowKeepAwake(enabled));
  }

  @override
  void dispose() {
    _setKeepAwake(false);
    super.dispose();
  }

  void _startDrag() {
    _standaloneDrag = 0;
    widget.onDragStart?.call();
  }

  void _updateDrag(double dy) {
    _standaloneDrag = math.max(0, _standaloneDrag + dy);
    widget.onDragUpdate?.call(dy);
  }

  void _endDrag(double velocity) {
    if (widget.onDragEnd case final end?) {
      end(velocity);
    } else if (_standaloneDrag > 38 || velocity > 450) {
      widget.onClose();
    }
  }

  void _navigate(String path) {
    final router = GoRouter.of(context);
    widget.onClose();
    router.push(path);
  }

  @override
  Widget build(BuildContext context) {
    final track = ref.watch(currentTrackProvider);
    final palette = track == null
        ? ArtworkPalette.fallback
        : ref
                  .watch(artworkPaletteProvider(ArtworkImage.sourceFor(track)))
                  .value ??
              ArtworkPalette.fallback;
    final (style, reducedSetting, hideHandle) = ref.watch(
      settingsProvider.select(
        (s) => (s.backgroundStyle, s.reducedMotion, s.hidePlayerHandle),
      ),
    );
    final reduced = reducedSetting || MediaQuery.disableAnimationsOf(context);
    final utility = _UtilityBar(
      mode: _mode,
      reduced: reduced,
      onSelect: (value) =>
          setState(() => _mode = _mode == value ? _PlayerMode.player : value),
      onRoom: () => _navigate('/me-and-u'),
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: MeusicTheme.dark,
        child: Scaffold(
          backgroundColor: const Color(0xFF111115),
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onVerticalDragStart: (_) => _startDrag(),
            onVerticalDragUpdate: (details) => _updateDrag(details.delta.dy),
            onVerticalDragEnd: (details) =>
                _endDrag(details.primaryVelocity ?? 0),
            onVerticalDragCancel: widget.onDragCancel,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ExcludeSemantics(
                  child: DynamicMeshBackground(
                    palette: palette,
                    style: style,
                    reducedMotion: reduced,
                  ),
                ),
                SafeArea(
                  child: Column(
                    children: [
                      SizedBox(
                        height: 44,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Positioned(
                              right: 8,
                              child: IconButton(
                                tooltip: 'Close Now Playing',
                                onPressed: widget.onClose,
                                icon: const Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                ),
                              ),
                            ),
                            if (!hideHandle)
                              Center(
                                child: Container(
                                  width: 38,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    color: Colors.white38,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (track != null && _mode != _PlayerMode.player)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                          child: Row(
                            children: [
                              ArtworkImage(track: track, size: 42),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      track.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      MeusicFormatters.artistList(
                                        track.artists,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const _PlayPauseButton(size: 30),
                            ],
                          ),
                        ),
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: reduced
                              ? Duration.zero
                              : const Duration(milliseconds: 220),
                          child: switch (_mode) {
                            _PlayerMode.lyrics => LyricsView(
                              onPullDownStart: _startDrag,
                              onPullDownUpdate: _updateDrag,
                              onPullDownEnd: _endDrag,
                              onPullDownCancel: widget.onDragCancel,
                            ),
                            _PlayerMode.queue => QueueView(
                              onPullDownStart: _startDrag,
                              onPullDownUpdate: _updateDrag,
                              onPullDownEnd: _endDrag,
                              onPullDownCancel: widget.onDragCancel,
                            ),
                            _PlayerMode.player =>
                              track == null
                                  ? const Center(child: Text('Nothing playing'))
                                  : _PlayerPage(
                                      track: track,
                                      reduced: reduced,
                                      onLyrics: () => setState(
                                        () => _mode = _PlayerMode.lyrics,
                                      ),
                                      onPullDownStart: _startDrag,
                                      onPullDownUpdate: _updateDrag,
                                      onPullDownEnd: _endDrag,
                                      onPullDownCancel: widget.onDragCancel,
                                    ),
                          },
                        ),
                      ),
                      utility,
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayerPage extends ConsumerWidget {
  const _PlayerPage({
    required this.track,
    required this.reduced,
    required this.onLyrics,
    required this.onPullDownStart,
    required this.onPullDownUpdate,
    required this.onPullDownEnd,
    this.onPullDownCancel,
  });
  final Track track;
  final bool reduced;
  final VoidCallback onLyrics, onPullDownStart;
  final VoidCallback? onPullDownCancel;
  final ValueChanged<double> onPullDownUpdate, onPullDownEnd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(playingProvider);
    final favorite = ref.watch(isFavoriteProvider(track.id));
    final hasArtist = track.openableArtists().isNotEmpty;
    final artistNames = MeusicFormatters.artistList(track.artists);
    final lease = ref.watch(activeLeaseProvider).value;
    final String? badge;
    if (lease?.isOfflineDownload == true ||
        track.source == TrackSource.offlineDownload) {
      badge = 'OFFLINE';
    } else if (lease?.isLocal == true || track.source == TrackSource.local) {
      badge = 'LOCAL';
    } else if (lease != null) {
      final mime = lease.mimeType?.toLowerCase() ?? '';
      final format = mime.contains('opus') || mime.contains('webm')
          ? 'OPUS'
          : mime.contains('aac') || mime.contains('mp4')
          ? 'AAC'
          : lease.qualityLabel.toUpperCase();
      badge = lease.bitrate == null
          ? format
          : '$format · ${(lease.bitrate! / 1000).round()}k';
    } else {
      badge = null;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final scroll = constraints.maxHeight < 460;
        final artWidth = math.min(
          414.0,
          math.max(0.0, constraints.maxWidth - 52),
        );
        Widget artwork(double size) => _SwipeArtwork(
          track: track,
          size: size,
          playing: playing,
          reduced: reduced,
        );
        final body = Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (scroll)
                    artwork(
                      math.min(
                        artWidth,
                        math.max(145, constraints.maxHeight - 228),
                      ),
                    )
                  else
                    Flexible(
                      child: LayoutBuilder(
                        builder: (context, space) =>
                            artwork(math.min(artWidth, space.maxHeight)),
                      ),
                    ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.5,
                              ),
                            ),
                            if (artistNames.isNotEmpty)
                              InkWell(
                                onTap: hasArtist
                                    ? () => openTrackArtist(context, ref, track)
                                    : null,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        artistNames,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 17,
                                          color: Colors.white.withValues(
                                            alpha: 0.78,
                                          ),
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    if (hasArtist)
                                      const Icon(
                                        Icons.chevron_right_rounded,
                                        size: 18,
                                        color: Colors.white54,
                                      ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: favorite ? 'Unfavorite' : 'Favorite',
                        onPressed: () async {
                          meusicHaptic(ref, selection: true);
                          try {
                            await ref
                                .read(libraryProvider.notifier)
                                .setFavorite(track, !favorite);
                          } catch (_) {
                            if (context.mounted) {
                              showMeusicMessage(
                                context,
                                'Could not update favorites.',
                              );
                            }
                          }
                        },
                        icon: TweenAnimationBuilder<double>(
                          key: ValueKey(favorite),
                          tween: Tween<double>(
                            begin: favorite && !reduced ? .7 : 1,
                            end: 1,
                          ),
                          duration: reduced
                              ? Duration.zero
                              : const Duration(milliseconds: 340),
                          curve: Curves.easeOutBack,
                          builder: (_, scale, child) =>
                              Transform.scale(scale: scale, child: child),
                          child: Icon(
                            favorite ? Icons.favorite : Icons.favorite_border,
                            color: favorite ? MeusicTheme.rose : Colors.white,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Track options',
                        icon: const Icon(Icons.more_horiz),
                        onPressed: () =>
                            showTrackContextSheet(context, ref, track),
                      ),
                    ],
                  ),
                  _Scrubber(key: ValueKey(track.id), track: track),
                  if (badge != null)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white12,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        child: Text(
                          badge,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: .8,
                          ),
                        ),
                      ),
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      IconButton(
                        tooltip: 'Previous track',
                        iconSize: 37,
                        icon: const Icon(Icons.skip_previous_rounded),
                        onPressed: () => runPlayerCommand(
                          context,
                          ref,
                          (h) => h.skipToPrevious(),
                          haptic: true,
                        ),
                      ),
                      const _PlayPauseButton(size: 55),
                      IconButton(
                        tooltip: 'Next track',
                        iconSize: 37,
                        icon: const Icon(Icons.skip_next_rounded),
                        onPressed: () => runPlayerCommand(
                          context,
                          ref,
                          (h) => h.skipToNext(),
                          haptic: true,
                        ),
                      ),
                    ],
                  ),
                  _LyricsPreview(
                    trackId: track.id,
                    reduced: reduced,
                    onTap: onLyrics,
                  ),
                ],
              ),
            ),
          ),
        );
        if (!scroll) return body;
        return SheetPullDown(
          onStart: onPullDownStart,
          onUpdate: onPullDownUpdate,
          onEnd: onPullDownEnd,
          onCancel: onPullDownCancel,
          child: SingleChildScrollView(
            physics: SheetPullDown.physics,
            child: body,
          ),
        );
      },
    );
  }
}

class _SwipeArtwork extends ConsumerStatefulWidget {
  const _SwipeArtwork({
    required this.track,
    required this.size,
    required this.playing,
    required this.reduced,
  });

  final Track track;
  final double size;
  final bool playing, reduced;

  @override
  ConsumerState<_SwipeArtwork> createState() => _SwipeArtworkState();
}

class _SwipeArtworkState extends ConsumerState<_SwipeArtwork> {
  double _dx = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
    key: const ValueKey('player-artwork'),
    behavior: HitTestBehavior.opaque,
    dragStartBehavior: DragStartBehavior.down,
    onHorizontalDragStart: (_) => _dx = 0,
    onHorizontalDragUpdate: (details) => _dx += details.delta.dx,
    onHorizontalDragEnd: (details) {
      final velocity = details.primaryVelocity ?? 0;
      if (_dx.abs() < 32 && velocity.abs() < 300) return;
      final next = (_dx.abs() >= 32 ? _dx : velocity) < 0;
      runPlayerCommand(
        context,
        ref,
        (handler) => next ? handler.skipToNext() : handler.skipToPrevious(),
        haptic: true,
      );
    },
    child: AnimatedScale(
      scale: widget.playing ? 1 : .86,
      duration: widget.reduced
          ? Duration.zero
          : const Duration(milliseconds: 420),
      curve: widget.playing ? Curves.easeOutBack : Curves.easeOutCubic,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [
            BoxShadow(
              color: Colors.black54,
              blurRadius: 31,
              offset: Offset(0, 17),
            ),
          ],
        ),
        child: ArtworkImage(track: widget.track, radius: 20, size: widget.size),
      ),
    ),
  );
}

class _LyricsPreview extends ConsumerWidget {
  const _LyricsPreview({
    required this.trackId,
    required this.reduced,
    required this.onTap,
  });

  final String trackId;
  final bool reduced;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(
      settingsProvider.select((s) => s.showLyricPreview),
    );
    final selection = enabled ? ref.watch(lyricsViewProvider) : null;
    final document = selection?.isLoading == false
        ? selection?.value?.document
        : null;
    LyricLine? line;
    if (document?.trackId == trackId &&
        const {
          LyricsGranularity.line,
          LyricsGranularity.word,
          LyricsGranularity.plain,
        }.contains(document?.granularity)) {
      final lines = document!.lines.where(
        (line) => line.text.trim().isNotEmpty,
      );
      line = lines.firstOrNull;
      if (line != null && document.granularity != LyricsGranularity.plain) {
        final at =
            (ref.watch(positionProvider).value ?? Duration.zero)
                .inMilliseconds -
            selection!.value!.offsetMs;
        for (final candidate in lines) {
          if (candidate.startMs != null &&
              candidate.startMs! <= at &&
              (line!.startMs == null ||
                  candidate.startMs! >= line.startMs! ||
                  line.startMs! > at)) {
            line = candidate;
          }
        }
      }
    }
    final child = line == null
        ? const SizedBox.shrink()
        : SizedBox(
            key: ValueKey(line.text),
            height: 34,
            child: TextButton(
              onPressed: onTap,
              style: TextButton.styleFrom(
                backgroundColor: Colors.white12,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                line.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          );
    if (reduced) return child;
    const duration = Duration(milliseconds: 200);
    return AnimatedSize(
      duration: duration,
      alignment: Alignment.topCenter,
      curve: Curves.easeOutCubic,
      child: AnimatedSwitcher(duration: duration, child: child),
    );
  }
}

Future<void> runPlayerCommand(
  BuildContext context,
  WidgetRef ref,
  Future<void> Function(MeusicAudioHandler) command, {
  bool haptic = false,
}) async {
  if (haptic) meusicHaptic(ref);
  try {
    await command(await ref.read(audioHandlerProvider.future));
  } catch (_) {
    if (context.mounted) {
      showMeusicMessage(context, 'Could not update playback.');
    }
  }
}

class _PlayPauseButton extends ConsumerWidget {
  const _PlayPauseButton({required this.size});
  final double size;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(playingProvider);
    return IconButton(
      tooltip: playing ? 'Pause' : 'Play',
      iconSize: size,
      icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
      onPressed: () => runPlayerCommand(
        context,
        ref,
        (h) => playing ? h.pause() : h.play(),
        haptic: true,
      ),
    );
  }
}

class _Scrubber extends ConsumerStatefulWidget {
  const _Scrubber({super.key, required this.track});
  final Track track;

  @override
  ConsumerState<_Scrubber> createState() => _ScrubberState();
}

class _ScrubberState extends ConsumerState<_Scrubber> {
  double? _drag;
  Future<void> _seek(double value) async {
    await runPlayerCommand(
      context,
      ref,
      (h) => h.seek(Duration(milliseconds: value.round())),
    );
    if (mounted && _drag == value) setState(() => _drag = null);
  }

  @override
  Widget build(BuildContext context) {
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final total =
        ref.watch(audioHandlerProvider).value?.duration?.inMilliseconds ??
        widget.track.durationMs ??
        0;
    final value = (_drag ?? position.inMilliseconds.toDouble()).clamp(
      0.0,
      math.max(0, total).toDouble(),
    );
    const stamp = TextStyle(color: Colors.white70, fontSize: 12);
    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: _drag == null ? 3 : 6,
            thumbShape: RoundSliderThumbShape(
              enabledThumbRadius: _drag == null ? 4 : 6,
            ),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            activeTrackColor: Colors.white,
            inactiveTrackColor: Colors.white24,
            thumbColor: Colors.white,
            showValueIndicator: ShowValueIndicator.never,
          ),
          child: Slider(
            value: value,
            max: math.max(1, total).toDouble(),
            padding: const EdgeInsets.symmetric(vertical: 9),
            onChanged: total <= 0
                ? null
                : (value) => setState(() => _drag = value),
            onChangeEnd: _seek,
            semanticFormatterCallback: (value) => MeusicFormatters.duration(
              Duration(milliseconds: value.round()),
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              MeusicFormatters.duration(Duration(milliseconds: value.round())),
              style: stamp.merge(MeusicTheme.tabularFigures),
            ),
            Text(
              '-${MeusicFormatters.duration(Duration(milliseconds: math.max(0, total - value.round())))}',
              style: stamp.merge(MeusicTheme.tabularFigures),
            ),
          ],
        ),
      ],
    );
  }
}

class _UtilityBar extends ConsumerWidget {
  const _UtilityBar({
    required this.mode,
    required this.reduced,
    required this.onSelect,
    required this.onRoom,
  });
  final _PlayerMode mode;
  final bool reduced;
  final ValueChanged<_PlayerMode> onSelect;
  final VoidCallback onRoom;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (shuffled, repeat) = ref.watch(
      queueStateProvider.select((state) {
        final queue = state.value;
        return (
          queue?.shuffleEnabled ?? false,
          queue?.repeatMode ?? RepeatMode.off,
        );
      }),
    );
    const badgeStyle = TextStyle(fontSize: 9, fontWeight: FontWeight.w800);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 2, 18, 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          IconButton(
            tooltip: 'Player',
            isSelected: mode == _PlayerMode.player,
            color: Colors.white70,
            selectedIcon: const Icon(Icons.album_rounded, color: Colors.white),
            icon: const Icon(Icons.album_outlined),
            onPressed: () => onSelect(_PlayerMode.player),
          ),
          IconButton(
            tooltip: 'Synced Lyrics',
            style: mode == _PlayerMode.lyrics
                ? IconButton.styleFrom(backgroundColor: Colors.white24)
                : null,
            isSelected: mode == _PlayerMode.lyrics,
            color: Colors.white70,
            selectedIcon: const Icon(
              Icons.speaker_notes_rounded,
              color: Colors.white,
            ),
            icon: const Icon(Icons.speaker_notes_outlined),
            onPressed: () => onSelect(_PlayerMode.lyrics),
          ),
          IconButton(
            tooltip: 'Me & U',
            color: Colors.white70,
            icon: const Icon(Icons.group_outlined),
            onPressed: onRoom,
          ),
          IconButton(
            tooltip: 'Sleep Timer & Speed',
            color: Colors.white70,
            icon: const Icon(Icons.timer_outlined),
            onPressed: () =>
                showMeusicSheet<void>(context, (_) => const _PlaybackOptions()),
          ),
          Stack(
            clipBehavior: Clip.none,
            children: [
              IconButton(
                tooltip: 'Up Next Queue',
                style: mode == _PlayerMode.queue
                    ? IconButton.styleFrom(backgroundColor: Colors.white24)
                    : null,
                isSelected: mode == _PlayerMode.queue,
                color: Colors.white70,
                selectedIcon: const Icon(
                  Icons.queue_music,
                  color: Colors.white,
                ),
                icon: const Icon(Icons.queue_music),
                onPressed: () => onSelect(_PlayerMode.queue),
              ),
              Positioned(
                top: 0,
                right: -7,
                child: IgnorePointer(
                  child: AnimatedSwitcher(
                    duration: reduced
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    transitionBuilder: (child, animation) => ScaleTransition(
                      scale: animation,
                      child: FadeTransition(opacity: animation, child: child),
                    ),
                    child: !shuffled && repeat == RepeatMode.off
                        ? const SizedBox.shrink()
                        : DecoratedBox(
                            key: ValueKey((shuffled, repeat)),
                            decoration: BoxDecoration(
                              color: MeusicTheme.rose,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 2,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (shuffled)
                                    const Icon(
                                      Icons.shuffle,
                                      size: 11,
                                      color: Colors.white,
                                      semanticLabel: 'Shuffle on',
                                    ),
                                  if (shuffled && repeat != RepeatMode.off)
                                    const SizedBox(width: 3),
                                  if (repeat != RepeatMode.off)
                                    Text(
                                      repeat == RepeatMode.all ? 'All' : '1',
                                      style: badgeStyle,
                                      semanticsLabel: repeat == RepeatMode.all
                                          ? 'Repeat all'
                                          : 'Repeat one',
                                    ),
                                ],
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PlaybackOptions extends ConsumerStatefulWidget {
  const _PlaybackOptions();

  @override
  ConsumerState<_PlaybackOptions> createState() => _PlaybackOptionsState();
}

class _PlaybackOptionsState extends ConsumerState<_PlaybackOptions> {
  int _sleepMinutes = 30;

  static String _formatMinutes(int minutes) {
    if (minutes < 60) return '${minutes}m';
    final hours = minutes ~/ 60;
    final rem = minutes % 60;
    return rem == 0 ? '${hours}h' : '${hours}h ${rem}m';
  }

  @override
  Widget build(BuildContext context) {
    final timer = ref.watch(sleepTimerProvider).value;
    final handler = ref.watch(audioHandlerProvider).value;
    final (
      speed,
      pitch,
      crossfade,
      skipSilence,
      normalization,
      eqEnabled,
      eqPreset,
    ) = ref.watch(
      settingsProvider.select(
        (s) => (
          s.playbackSpeed,
          s.playbackPitch,
          s.crossfadeSeconds,
          s.skipSilence,
          s.loudnessNormalization,
          s.equalizerEnabled,
          s.equalizerPreset,
        ),
      ),
    );
    final settings = ref.read(settingsProvider.notifier);
    final label = switch (timer?.mode) {
      SleepTimerMode.duration =>
        '${MeusicFormatters.duration(timer!.remaining!)} remaining (30s fade-out)',
      SleepTimerMode.endOfTrack => 'End of track (fade-out)',
      _ => 'Off',
    };
    final eqLabel = eqEnabled ? EqualizerPreset.fromId(eqPreset).label : 'Off';
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.78;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxSheetHeight),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          ListTile(
            title: Text(
              'Playback Options',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            subtitle: Text('Sleep timer · $label'),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(
              spacing: 7,
              runSpacing: 4,
              children: [
                for (final minutes in const [5, 15, 30, 60, 120])
                  ActionChip(
                    label: Text(_formatMinutes(minutes)),
                    onPressed: handler == null
                        ? null
                        : () {
                            setState(() => _sleepMinutes = minutes);
                            handler.setSleepTimer(Duration(minutes: minutes));
                          },
                  ),
                ActionChip(
                  label: const Text('End of Track'),
                  onPressed: handler?.sleepAtEndOfTrack,
                ),
                if (timer?.mode != null &&
                    timer?.mode != SleepTimerMode.inactive)
                  ActionChip(
                    label: const Text('Cancel Timer'),
                    onPressed: handler?.cancelSleepTimer,
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Custom timer: ${_formatMinutes(_sleepMinutes)}',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Decrease 5m',
                  onPressed: _sleepMinutes <= 5
                      ? null
                      : () => setState(
                          () => _sleepMinutes = (_sleepMinutes - 5).clamp(5, 720),
                        ),
                  icon: const Icon(Icons.remove_circle_outline_rounded),
                ),
                IconButton(
                  tooltip: 'Increase 5m',
                  onPressed: _sleepMinutes >= 720
                      ? null
                      : () => setState(
                          () => _sleepMinutes = (_sleepMinutes + 5).clamp(5, 720),
                        ),
                  icon: const Icon(Icons.add_circle_outline_rounded),
                ),
                TextButton(
                  onPressed: handler == null
                      ? null
                      : () => handler.setSleepTimer(
                          Duration(minutes: _sleepMinutes),
                        ),
                  child: Text('Start ${_formatMinutes(_sleepMinutes)}'),
                ),
              ],
            ),
          ),
          Slider(
            min: 5,
            max: 720,
            divisions: 143,
            value: _sleepMinutes.toDouble().clamp(5, 720),
            label: _formatMinutes(_sleepMinutes),
            onChanged: (value) {
              final snapped = ((value / 5).round() * 5).clamp(5, 720);
              setState(() => _sleepMinutes = snapped);
            },
            onChangeEnd: handler == null
                ? null
                : (value) {
                    final snapped = ((value / 5).round() * 5).clamp(5, 720);
                    handler.setSleepTimer(Duration(minutes: snapped));
                  },
          ),
          const Divider(),
          ListTile(
            title: const Text('Equalizer'),
            subtitle: Text(eqLabel),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              final router = GoRouter.of(context);
              Navigator.of(context).pop();
              ref.read(playerExpandedProvider.notifier).setExpanded(false);
              router.push('/settings/equalizer');
            },
          ),
          ListTile(
            title: const Text('Crossfade'),
            subtitle: Text(crossfade == 0 ? 'Off' : '${crossfade}s'),
          ),
          Slider(
            min: 0,
            max: 12,
            divisions: 12,
            value: crossfade.toDouble().clamp(0, 12),
            label: crossfade == 0 ? 'Off' : '${crossfade}s',
            onChanged: (value) => settings.update(
              (s) => s.copyWith(crossfadeSeconds: value.round().clamp(0, 12)),
            ),
          ),
          ListTile(
            title: const Text('Playback Speed'),
            subtitle: Text('${speed.toStringAsFixed(2)}×'),
            trailing: speed == 1.0
                ? null
                : TextButton(
                    onPressed: () =>
                        settings.update((s) => s.copyWith(playbackSpeed: 1.0)),
                    child: const Text('Reset'),
                  ),
          ),
          Slider(
            min: .5,
            max: 2,
            divisions: 30,
            value: speed.clamp(.5, 2),
            label: '${speed.toStringAsFixed(2)}×',
            onChanged: (value) => settings.update(
              (s) => s.copyWith(
                playbackSpeed: (value * 20).round() / 20,
              ),
            ),
          ),
          ListTile(
            title: const Text('Playback Pitch'),
            subtitle: Text('${pitch.toStringAsFixed(2)}×'),
            trailing: pitch == 1.0
                ? null
                : TextButton(
                    onPressed: () =>
                        settings.update((s) => s.copyWith(playbackPitch: 1.0)),
                    child: const Text('Reset'),
                  ),
          ),
          Slider(
            min: .5,
            max: 2,
            divisions: 30,
            value: pitch.clamp(.5, 2),
            label: '${pitch.toStringAsFixed(2)}×',
            onChanged: (value) => settings.update(
              (s) => s.copyWith(
                playbackPitch: (value * 20).round() / 20,
              ),
            ),
          ),
          SwitchListTile(
            title: const Text('Skip Silence'),
            value: skipSilence,
            onChanged: (value) =>
                settings.update((s) => s.copyWith(skipSilence: value)),
          ),
          SwitchListTile(
            title: const Text('Loudness Normalization'),
            value: normalization,
            onChanged: (value) =>
                settings.update((s) => s.copyWith(loudnessNormalization: value)),
          ),
        ],
      ),
    );
  }
}
