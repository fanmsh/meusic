import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/constants/meusic_assets.dart';
import '../../../core/theme/meusic_theme.dart';
import '../../../data/models/room_models.dart';
import '../../../data/models/track.dart';
import '../../../providers/core_providers.dart';
import '../../../providers/player_providers.dart';
import '../../../providers/room_providers.dart';
import '../../components/artwork_image.dart';
import '../../components/glass_panel.dart';
import '../../components/media_card.dart';
import '../../components/section_header.dart';
import '../screen_components.dart';

class MeAndUScreen extends ConsumerStatefulWidget {
  const MeAndUScreen({super.key});
  @override
  ConsumerState<MeAndUScreen> createState() => _MeAndUScreenState();
}

class _MeAndUScreenState extends ConsumerState<MeAndUScreen> {
  static const _nameKey = 'me_and_u_display_name';
  final _name = TextEditingController();
  final _code = TextEditingController();
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    _restoreName();
  }

  Future<void> _restoreName() async {
    try {
      final prefs = await ref.read(sharedPreferencesProvider.future);
      if (mounted && _name.text.isEmpty) {
        _name.text = prefs.getString(_nameKey) ?? '';
      }
    } catch (_) {
      // Display name can still be entered without persisted preferences.
    }
  }

  Future<void> _start({required bool create}) async {
    final service = ref.read(meAndUServiceProvider);
    if (!service.hasRelayUrl) {
      notice(context, 'Set a Relay WebSocket URL in Settings first.');
      return;
    }
    final name = _name.text.trim();
    final code = _code.text.trim();
    if (name.isEmpty) {
      notice(context, 'Enter a display name first.');
      return;
    }
    if (!create && code.isEmpty) {
      notice(context, 'Enter a room code first.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _starting = true);
    final preferences = ref.read(sharedPreferencesProvider.future);
    try {
      await reportAction(context, () async {
        try {
          await (await preferences).setString(_nameKey, name);
        } catch (_) {}
        if (!mounted) return;
        if (create) {
          await service.create(name);
        } else {
          await service.join(code, name);
        }
      });
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.watch(meAndUServiceProvider);
    final room = ref.watch(roomStateProvider).value ?? service.state;
    final host = ref.watch(roomIsHostProvider);
    final requests = ref.watch(roomPendingJoinsProvider).value ?? [];
    final current = ref.watch(currentTrackProvider);
    final connected = room.roomId.isNotEmpty;
    final hasRelay = service.hasRelayUrl;
    final pending =
        room.syncStatus == RoomSyncStatus.connecting ||
        room.syncStatus == RoomSyncStatus.waitingForApproval;
    final nowPlaying = room.entries
        .where((entry) => entry.entryId == room.currentEntryId)
        .firstOrNull
        ?.track;
    final canSuggest =
        current != null &&
        current.source == TrackSource.ytMusic &&
        current.localUri == null &&
        RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(current.id) &&
        room.syncStatus == RoomSyncStatus.synced;
    final status = switch (room.syncStatus) {
      RoomSyncStatus.idle => 'Not connected',
      RoomSyncStatus.connecting => 'Connecting',
      RoomSyncStatus.waitingForApproval => 'Waiting for host approval',
      RoomSyncStatus.synced => 'Synced',
      RoomSyncStatus.buffering => 'Buffering',
      RoomSyncStatus.reconnecting => 'Reconnecting',
      RoomSyncStatus.unavailable => 'Room unavailable',
    };
    return MusicPage(
      'Me & U',
      children: [
        const MediaCard(
          title: 'Me & U',
          subtitle: 'Me & U & Music',
          artworkUrl: MeusicAssets.heroBanner,
          style: MediaCardStyle.editorial,
        ),
        const SizedBox(height: 10),
        const Text(
          'Listen together in a private room. Only catalog track references are shared.',
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            Icons.circle,
            size: 12,
            color: room.syncStatus == RoomSyncStatus.synced
                ? MeusicTheme.roseCrimson
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          title: Text(status),
        ),
        if (!connected) ...[
          if (!hasRelay)
            Card(
              child: ListTile(
                leading: const Icon(Icons.dns_outlined),
                title: const Text('Relay Server Required'),
                subtitle: const Text(
                  'Configure your own WebSocket relay URL in Settings to create or join a Me & U room.',
                ),
                trailing: TextButton(
                  onPressed: () => context.push('/settings'),
                  child: const Text('Open Settings'),
                ),
              ),
            ),
          TextField(
            controller: _name,
            maxLength: 32,
            textCapitalization: TextCapitalization.words,
            enabled: hasRelay && !pending && !_starting,
            decoration: const InputDecoration(labelText: 'Display name'),
          ),
          FilledButton.icon(
            onPressed: !hasRelay || pending || _starting
                ? null
                : () => _start(create: true),
            icon: const Icon(Icons.group_add_outlined),
            label: const Text('Create Private Room'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            maxLength: 24,
            textCapitalization: TextCapitalization.characters,
            enabled: hasRelay && !pending && !_starting,
            decoration: const InputDecoration(labelText: 'Room code'),
            onSubmitted: (_) => _start(create: false),
          ),
          FilledButton.tonal(
            onPressed: !hasRelay || pending || _starting
                ? null
                : () => _start(create: false),
            child: const Text('Join with Room Code'),
          ),
          if (pending || _starting)
            TextButton(
              onPressed: _starting
                  ? null
                  : () => reportAction(context, service.leave),
              child: const Text('Cancel'),
            ),
        ] else ...[
          GlassPanel(
            radius: 16,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Room Code'),
                  SelectableText(
                    room.roomId,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton.icon(
                        label: const Text('Copy'),
                        icon: const Icon(Icons.copy_outlined),
                        onPressed: () => reportAction(context, () async {
                          await Clipboard.setData(
                            ClipboardData(text: room.roomId),
                          );
                          if (context.mounted) {
                            notice(context, 'Room code copied.');
                          }
                        }),
                      ),
                      Builder(
                        builder: (button) => TextButton.icon(
                          label: const Text('Share'),
                          icon: const Icon(Icons.ios_share),
                          onPressed: () => reportAction(context, () async {
                            final box = button.findRenderObject() as RenderBox?;
                            await SharePlus.instance.share(
                              ShareParams(
                                text:
                                    'Join my Me & U room on Meusic with code ${room.roomId}.',
                                sharePositionOrigin: box == null
                                    ? null
                                    : box.localToGlobal(Offset.zero) & box.size,
                              ),
                            );
                          }),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SectionHeader('Participants'),
          for (final participant in room.participants)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.person_outline),
              title: Text(participant.displayName),
              trailing: participant.id == room.hostId
                  ? const Chip(label: Text('Host'))
                  : null,
            ),
          if (host && requests.isNotEmpty) const SectionHeader('Join Requests'),
          if (host)
            for (final request in requests)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(request.displayName),
                trailing: _Decisions(
                  approve: () => service.decideJoin(request.id, approve: true),
                  dismiss: () => service.decideJoin(request.id, approve: false),
                ),
              ),
          const SectionHeader('Now Playing'),
          Card(
            child: ListTile(
              leading: ArtworkImage(track: nowPlaying, size: 46),
              title: Text(nowPlaying?.title ?? 'Nothing playing yet'),
              subtitle: nowPlaying == null
                  ? null
                  : Text(room.playing ? 'Playing together' : 'Paused'),
            ),
          ),
          const SectionHeader('Track Suggestions'),
          if (host && room.suggestions.isEmpty)
            const ScreenMessage('No suggestions yet.'),
          if (host)
            for (final suggestion in room.suggestions)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: ArtworkImage(track: suggestion.track, size: 40),
                title: Text(suggestion.track.title),
                trailing: _Decisions(
                  approve: () =>
                      service.decideSuggestion(suggestion.id, approve: true),
                  dismiss: () =>
                      service.decideSuggestion(suggestion.id, approve: false),
                ),
              ),
          if (!host)
            TextButton.icon(
              onPressed: canSuggest
                  ? () {
                      service.suggest(current);
                      notice(context, 'Track suggested to the host.');
                    }
                  : null,
              icon: const Icon(Icons.add),
              label: const Text('Suggest Current Track'),
            ),
          if (!host && !canSuggest)
            const ScreenMessage('Play a catalog track to suggest it.'),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(
              onPressed: () => reportAction(context, service.leave),
              child: const Text('Leave Room'),
            ),
          ),
        ],
      ],
    );
  }
}

class _Decisions extends StatelessWidget {
  const _Decisions({required this.approve, required this.dismiss});
  final VoidCallback approve, dismiss;
  @override
  Widget build(BuildContext context) => Wrap(
    children: [
      IconButton(
        tooltip: 'Approve',
        onPressed: approve,
        icon: const Icon(Icons.check),
      ),
      IconButton(
        tooltip: 'Dismiss',
        onPressed: dismiss,
        icon: const Icon(Icons.close),
      ),
    ],
  );
}
