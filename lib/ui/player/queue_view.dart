import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../audio/meusic_audio_handler.dart';
import '../../core/theme/meusic_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/meusic_haptics.dart';
import '../../data/models/queue_models.dart';
import '../../providers/core_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_providers.dart';
import '../components/add_to_playlist_sheet.dart';
import '../components/glass_panel.dart';
import '../components/track_tile.dart';
import 'sheet_pull_down.dart';

class QueueView extends ConsumerStatefulWidget {
  const QueueView({
    super.key,
    this.onPullDownStart,
    this.onPullDownUpdate,
    this.onPullDownEnd,
    this.onPullDownCancel,
  });

  final VoidCallback? onPullDownStart, onPullDownCancel;
  final ValueChanged<double>? onPullDownUpdate, onPullDownEnd;

  @override
  ConsumerState<QueueView> createState() => _QueueViewState();
}

class _QueueViewState extends ConsumerState<QueueView> {
  final _removing = <String>{};
  final _scroll = ScrollController(keepScrollOffset: false);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _command(
    Future<void> Function(MeusicAudioHandler) command,
  ) async {
    try {
      await command(await ref.read(audioHandlerProvider.future));
    } catch (_) {
      if (mounted) showMeusicMessage(context, 'Could not update the queue.');
    }
  }

  Future<void> _remove(QueueEntry entry, int index) async {
    setState(() => _removing.add(entry.entryId));
    try {
      final handler = await ref.read(audioHandlerProvider.future);
      await handler.removeUpcomingEntry(entry.entryId);
      if (mounted) {
        showMeusicMessage(
          context,
          'Removed from Up Next',
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              try {
                await handler.undoUpcomingRemoval(entry, index: index);
              } catch (_) {
                if (mounted) {
                  showMeusicMessage(context, 'Could not restore the track.');
                }
              }
            },
          ),
        );
      }
    } catch (_) {
      if (mounted) showMeusicMessage(context, 'Could not remove the track.');
    } finally {
      if (mounted) setState(() => _removing.remove(entry.entryId));
    }
  }

  Future<void> _saveQueue(QueueState queue) async {
    final name = await showPlaylistNameDialog(
      context,
      title: 'Save Queue as Playlist',
    );
    if (!mounted || name == null) return;
    try {
      await ref
          .read(libraryActionsProvider)
          .saveQueueAsPlaylist(
            name,
            queue.entries
                .skip(queue.currentIndex < 0 ? 0 : queue.currentIndex)
                .map((entry) => entry.track)
                .toList(),
          );
      if (mounted) showMeusicMessage(context, 'Playlist saved');
    } catch (_) {
      if (mounted) showMeusicMessage(context, 'Could not save the playlist.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final queue = ref.watch(queueStateProvider).value;
    if (queue == null) return const Center(child: CircularProgressIndicator());
    final first = queue.currentIndex + 1;
    final rows = queue.entries.indexed
        .skip(first)
        .where((row) => !_removing.contains(row.$2.entryId))
        .toList();
    final repeat = switch (queue.repeatMode) {
      RepeatMode.off => 'Off',
      RepeatMode.all => 'All',
      RepeatMode.one => 'One',
    };
    FilterChip controlChip({
      required String label,
      required bool selected,
      required ValueChanged<bool> onSelected,
      IconData? icon,
    }) => FilterChip(
      label: Text(label),
      labelStyle: const TextStyle(color: Colors.white, fontSize: 12),
      shape: const StadiumBorder(),
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      labelPadding: const EdgeInsets.symmetric(horizontal: 3),
      avatar: icon == null ? null : Icon(icon, size: 16, color: Colors.white),
      backgroundColor: Colors.white.withValues(alpha: 0.14),
      selectedColor: MeusicTheme.rose,
      side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
      showCheckmark: false,
      selected: selected,
      onSelected: onSelected,
    );
    return SheetPullDown(
      onStart: widget.onPullDownStart,
      onUpdate: widget.onPullDownUpdate,
      onEnd: widget.onPullDownEnd,
      onCancel: widget.onPullDownCancel,
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.white],
        ).createShader(Rect.fromLTWH(0, 0, bounds.width, 12)),
        child: ReorderableListView.builder(
          scrollController: _scroll,
          physics: widget.onPullDownUpdate == null
              ? null
              : SheetPullDown.physics,
          buildDefaultDragHandles: false,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 18),
          header: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (queue.currentEntry case final current?) ...[
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    'Now Playing',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                ),
                TrackTile(
                  track: current.track,
                  showMore: false,
                  swipePlayNext: false,
                  showAlbum: false,
                ),
              ],
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                child: Wrap(
                  spacing: 7,
                  runSpacing: 6,
                  children: [
                    controlChip(
                      label: 'Shuffle',
                      icon: Icons.shuffle,
                      selected: queue.shuffleEnabled,
                      onSelected: (_) {
                        meusicHaptic(ref, selection: true);
                        _command((handler) => handler.toggleShuffle());
                      },
                    ),
                    controlChip(
                      label: 'Repeat $repeat',
                      icon: queue.repeatMode == RepeatMode.one
                          ? Icons.repeat_one
                          : Icons.repeat,
                      selected: queue.repeatMode != RepeatMode.off,
                      onSelected: (_) {
                        meusicHaptic(ref, selection: true);
                        _command((handler) => handler.cycleRepeat());
                      },
                    ),
                    controlChip(
                      label: 'Autoplay ∞',
                      selected: queue.autoplayEnabled,
                      onSelected: (enabled) => ref
                          .read(settingsProvider.notifier)
                          .update((s) => s.copyWith(autoplayEnabled: enabled)),
                    ),
                  ],
                ),
              ),
              if (queue.autoplayEnabled && queue.repeatMode != RepeatMode.off)
                const Padding(
                  padding: EdgeInsets.fromLTRB(12, 0, 12, 4),
                  child: Text(
                    'Autoplay is paused while Repeat is active.',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
              Wrap(
                spacing: 4,
                children: [
                  TextButton.icon(
                    onPressed: queue.entries.isEmpty
                        ? null
                        : () => _saveQueue(queue),
                    icon: const Icon(Icons.playlist_add),
                    label: const Text('Save Queue as Playlist'),
                  ),
                  TextButton(
                    onPressed: rows.isEmpty
                        ? null
                        : () => _command((handler) => handler.clearUpcoming()),
                    child: const Text('Clear Upcoming'),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: Text(
                  rows.isEmpty ? 'Nothing is queued next' : 'Up Next',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          itemCount: rows.length,
          onReorderItem: (from, to) => _command((handler) async {
            final snapshot = handler.queueState;
            final index = snapshot.entries.indexWhere(
              (e) => e.entryId == rows[from].$2.entryId,
            );
            final target = snapshot.entries.indexWhere(
              (e) => e.entryId == rows[to].$2.entryId,
            );
            if (index > snapshot.currentIndex &&
                target > snapshot.currentIndex) {
              await handler.reorder(index, target);
            }
          }),
          itemBuilder: (context, index) {
            final (absolute, entry) = rows[index];
            final artistNames = MeusicFormatters.artistList(
              entry.track.artists,
            );
            final lane = switch (entry.lane) {
              QueueLane.user => 'Play Next',
              QueueLane.autoplay => 'Autoplay',
              QueueLane.context || QueueLane.history => 'Up Next',
            };
            return Dismissible(
              key: ValueKey(entry.entryId),
              direction: DismissDirection.endToStart,
              background: const ColoredBox(
                color: Color(0xFF991F35),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Icon(Icons.delete_outline, color: Colors.white),
                  ),
                ),
              ),
              onDismissed: (_) => _remove(entry, absolute),
              child: TrackTile(
                track: entry.track,
                swipePlayNext: false,
                showMore: false,
                subtitle: artistNames.isEmpty ? lane : '$artistNames • $lane',
                onTap: () {
                  meusicHaptic(ref);
                  _command((handler) async {
                    final snapshot = handler.queueState;
                    final target = snapshot.entries.indexWhere(
                      (e) => e.entryId == entry.entryId,
                    );
                    if (target > snapshot.currentIndex) {
                      await handler.skipToQueueItem(target);
                    }
                  });
                },
                trailing: ReorderableDragStartListener(
                  index: index,
                  child: const Padding(
                    padding: EdgeInsets.all(12),
                    child: Icon(
                      Icons.drag_handle,
                      semanticLabel: 'Reorder track',
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
