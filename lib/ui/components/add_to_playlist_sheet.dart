import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/track.dart';
import '../../providers/library_providers.dart';
import 'glass_panel.dart';

Future<String?> showPlaylistNameDialog(
  BuildContext context, {
  String title = 'New Playlist',
}) => showDialog<String>(
  context: context,
  builder: (_) => _PlaylistNameDialog(title: title),
);

class _PlaylistNameDialog extends StatefulWidget {
  const _PlaylistNameDialog({required this.title});
  final String title;

  @override
  State<_PlaylistNameDialog> createState() => _PlaylistNameDialogState();
}

class _PlaylistNameDialogState extends State<_PlaylistNameDialog> {
  String _name = '';
  void _submit() {
    if (_name.trim().isNotEmpty) Navigator.pop(context, _name.trim());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      autofocus: true,
      textCapitalization: TextCapitalization.words,
      textInputAction: TextInputAction.done,
      decoration: const InputDecoration(labelText: 'Playlist name'),
      onChanged: (name) => setState(() => _name = name),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _name.trim().isEmpty ? null : _submit,
        child: const Text('Save'),
      ),
    ],
  );
}

Future<bool?> showAddToPlaylistSheet(BuildContext context, Track track) =>
    showMeusicSheet<bool>(context, (_) => AddToPlaylistSheet(track: track));

class AddToPlaylistSheet extends ConsumerStatefulWidget {
  const AddToPlaylistSheet({super.key, required this.track});
  final Track track;

  @override
  ConsumerState<AddToPlaylistSheet> createState() => _AddToPlaylistSheetState();
}

class _AddToPlaylistSheetState extends ConsumerState<AddToPlaylistSheet> {
  bool _busy = false;

  Future<void> _save({String? playlistId, String? name}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final actions = ref.read(libraryActionsProvider);
      if (name != null) {
        await actions.saveQueueAsPlaylist(name, [widget.track]);
      } else {
        await actions.addTrackToPlaylist(playlistId!, widget.track);
      }
      if (mounted) Navigator.pop(context, true);
    } on Exception {
      if (mounted) {
        setState(() => _busy = false);
        showMeusicMessage(context, 'Could not save to the playlist.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final playlists = ref.watch(userPlaylistsProvider);
    return ListView(
      shrinkWrap: true,
      children: [
        ListTile(
          title: Text(
            'Add to Playlist',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        ListTile(
          leading: const Icon(Icons.add_circle_outline),
          title: const Text('New Playlist'),
          onTap: _busy
              ? null
              : () async {
                  final name = await showPlaylistNameDialog(context);
                  if (mounted && name != null) await _save(name: name);
                },
        ),
        ...playlists.when(
          data: (items) => [
            for (final item in items)
              ListTile(
                leading: const Icon(Icons.queue_music),
                title: Text(item.name),
                onTap: _busy ? null : () => _save(playlistId: item.id),
              ),
          ],
          loading: () => [const LinearProgressIndicator()],
          error: (_, _) => [
            ListTile(
              title: const Text('Playlists unavailable'),
              onTap: () => ref.invalidate(userPlaylistsProvider),
            ),
          ],
        ),
      ],
    );
  }
}
