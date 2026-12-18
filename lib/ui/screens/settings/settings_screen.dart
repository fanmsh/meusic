import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../../core/constants/meusic_assets.dart';
import '../../../core/utils/audio_effects.dart';
import '../../../data/auth/google_auth_service.dart';
import '../../../data/backup/library_backup_service.dart';
import '../../../data/models/playlist_models.dart';
import '../../../data/models/settings_models.dart';
import '../../../providers/auth_providers.dart';
import '../../../providers/backup_providers.dart';
import '../../../providers/core_providers.dart';
import '../../components/artwork_image.dart';
import '../../components/section_header.dart';
import '../google_account_controls.dart';
import '../library/playlist_detail_screen.dart';
import '../screen_components.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _restore(BuildContext context, LibraryBackupService service) =>
      reportAction(context, () async {
        final backups = await service.listBackups();
        if (!context.mounted) return;
        if (backups.isEmpty) {
          notice(context, 'No backups found.');
          return;
        }
        final backup = await showDialog<SavedBackup>(
          context: context,
          builder: (context) => SimpleDialog(
            title: const Text('Restore Backup'),
            children: [
              for (final item in backups)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, item),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(DateFormat.yMMMd().add_jms().format(item.createdAt)),
                      Text(storageLabel(item.size)),
                    ],
                  ),
                ),
            ],
          ),
        );
        if (!context.mounted || backup == null) return;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Restore backup?'),
            content: const Text(
              'This merges favorites and listening history and restores saved '
              'settings and playlists. Playlists with matching IDs will be replaced.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Restore'),
              ),
            ],
          ),
        );
        if (!context.mounted || confirmed != true) return;
        final count = await service.restoreBackup(backup.file);
        if (context.mounted) {
          notice(context, 'Restored $count library records.');
        }
      });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final storage = ref.watch(downloadStorageProvider);
    final auth = ref.watch(googleAuthProvider);
    final profile = auth.isSignedIn ? auth.profile : null;
    final signingIn = auth.status == GoogleAuthStatus.signingIn;
    final edit = ref.read(settingsProvider.notifier).update;
    const quality = {
      AudioQuality.auto: 'Auto',
      AudioQuality.high: 'High',
      AudioQuality.medium: 'Medium',
      AudioQuality.low: 'Low',
    };
    const themes = {
      AppThemeMode.system: 'System',
      AppThemeMode.dark: 'Dark',
      AppThemeMode.oled: 'OLED Black',
      AppThemeMode.light: 'Light',
    };
    const backgrounds = {
      PlayerBackgroundStyle.dynamicMesh: 'Dynamic Mesh',
      PlayerBackgroundStyle.ambientWash: 'Ambient Wash',
      PlayerBackgroundStyle.minimalDark: 'Minimal Dark',
    };
    return MusicPage(
      'Settings',
      children: [
        _Group('Account', [
          if (profile == null)
            ListTile(
              leading: const Icon(Icons.login_rounded),
              title: Text(
                signingIn ? 'Signing in…' : 'Sign in to YouTube Music',
              ),
              subtitle: auth.error == null ? null : Text(auth.error!),
              onTap: signingIn ? null : () => signInWithGoogle(context, ref),
            )
          else ...[
            ListTile(
              leading: GoogleAccountAvatar(profile),
              title: Text(profile.displayName ?? 'YouTube Music'),
              subtitle: switch ([
                if (profile.email.isNotEmpty) profile.email,
                if (auth.isBrandAccount) 'Brand channel',
              ]) {
                [] => null,
                final parts => Text(parts.join(' • ')),
              },
            ),
            ListTile(
              leading: const Icon(Icons.switch_account_outlined),
              title: const Text('Switch Channel'),
              onTap: signingIn ? null : () => switchYouTubeChannel(context, ref),
            ),
            ListTile(
              leading: const Icon(Icons.refresh),
              title: const Text('Refresh YouTube Library'),
              onTap: () => reportAction(context, () async {
                ref.invalidate(youtubeAccountPlaylistsProvider);
                await fetchCatalog(ref, youtubeAccountPlaylistsProvider(null));
                if (context.mounted) {
                  notice(context, 'YouTube Music library refreshed.');
                }
              }),
            ),
            ListTile(
              leading: const Icon(Icons.logout_rounded),
              title: const Text('Sign Out'),
              onTap: signingIn ? null : () => confirmGoogleSignOut(context, ref),
            ),
          ],
        ]),
        _Group('Appearance', [
          _Choice(
            'Theme',
            settings.themeMode,
            themes,
            (value) => edit((s) => s.copyWith(themeMode: value)),
          ),
          _Choice(
            'Player Background',
            settings.backgroundStyle,
            backgrounds,
            (value) => edit((s) => s.copyWith(backgroundStyle: value)),
          ),
          SwitchListTile(
            title: const Text('Liquid Glass'),
            value: settings.glassEnabled,
            onChanged: (value) => edit((s) => s.copyWith(glassEnabled: value)),
          ),
          SwitchListTile(
            title: const Text('Reduced Motion'),
            value: settings.reducedMotion,
            onChanged: (value) => edit((s) => s.copyWith(reducedMotion: value)),
          ),
          SwitchListTile(
            title: const Text('Hide Player Handle'),
            value: settings.hidePlayerHandle,
            onChanged: (value) =>
                edit((s) => s.copyWith(hidePlayerHandle: value)),
          ),
          SwitchListTile(
            title: const Text('Lyrics Preview in Player'),
            value: settings.showLyricPreview,
            onChanged: (value) =>
                edit((s) => s.copyWith(showLyricPreview: value)),
          ),
        ]),
        _Group('Audio & Playback', [
          ListTile(
            title: const Text('Equalizer'),
            subtitle: Text(
              settings.equalizerEnabled
                  ? EqualizerPreset.fromId(settings.equalizerPreset).label
                  : 'Off',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push('/settings/equalizer'),
          ),
          _Choice('Crossfade', settings.crossfadeSeconds, {
            for (final sec in const [0, 2, 4, 6, 8, 10, 12])
              sec: sec == 0 ? 'Off' : '${sec}s',
            settings.crossfadeSeconds: settings.crossfadeSeconds == 0
                ? 'Off'
                : '${settings.crossfadeSeconds}s',
          }, (value) => edit((s) => s.copyWith(crossfadeSeconds: value))),
          _Choice(
            'Wi-Fi Quality',
            settings.wifiQuality,
            quality,
            (value) => edit((s) => s.copyWith(wifiQuality: value)),
          ),
          _Choice(
            'Mobile Quality',
            settings.mobileQuality,
            quality,
            (value) => edit((s) => s.copyWith(mobileQuality: value)),
          ),
          SwitchListTile(
            title: const Text('Autoplay'),
            value: settings.autoplayEnabled,
            onChanged: (value) =>
                edit((s) => s.copyWith(autoplayEnabled: value)),
          ),
          SwitchListTile(
            title: const Text('Skip Silence'),
            value: settings.skipSilence,
            onChanged: (value) => edit((s) => s.copyWith(skipSilence: value)),
          ),
          SwitchListTile(
            title: const Text('Loudness Normalization'),
            value: settings.loudnessNormalization,
            onChanged: (value) =>
                edit((s) => s.copyWith(loudnessNormalization: value)),
          ),
          _Choice('Playback Speed', settings.playbackSpeed, {
            for (final rate in const [.5, .75, 1.0, 1.25, 1.5, 1.75, 2.0])
              rate: '${rate}x',
            settings.playbackSpeed: '${settings.playbackSpeed}x',
          }, (value) => edit((s) => s.copyWith(playbackSpeed: value))),
          _Choice('Playback Pitch', settings.playbackPitch, {
            for (final rate in const [.5, .75, .9, 1.0, 1.1, 1.25, 1.5, 2.0])
              rate: '${rate}x',
            settings.playbackPitch: '${settings.playbackPitch}x',
          }, (value) => edit((s) => s.copyWith(playbackPitch: value))),
          SwitchListTile(
            title: const Text('Listening History'),
            value: settings.listeningHistoryEnabled,
            onChanged: (value) =>
                edit((s) => s.copyWith(listeningHistoryEnabled: value)),
          ),
          SwitchListTile(
            title: const Text('Playback Haptics'),
            value: settings.hapticsEnabled,
            onChanged: (value) =>
                edit((s) => s.copyWith(hapticsEnabled: value)),
          ),
          SwitchListTile(
            title: const Text('Keep Screen On in Player'),
            value: settings.keepScreenOn,
            onChanged: (value) => edit((s) => s.copyWith(keepScreenOn: value)),
          ),
        ]),
        _Group('Home', [
          SwitchListTile(
            title: const Text('Speed Dial on Home'),
            value:
                settings.speedDialEnabled ||
                settings.homeSections.any(
                  (pref) => pref.sectionId == 'speed_dial' && pref.visible,
                ),
            onChanged: (value) => edit(
              (s) => s.copyWith(
                speedDialEnabled: value,
                homeSections: [
                  for (final pref in s.homeSections)
                    if (pref.sectionId == 'speed_dial')
                      HomeSectionPref(
                        sectionId: pref.sectionId,
                        position: pref.position,
                        visible: value,
                      )
                    else
                      pref,
                ],
              ),
            ),
          ),
          SwitchListTile(
            title: const Text('Hide Category Chips'),
            value: settings.hideCategoryChips,
            onChanged: (value) =>
                edit((s) => s.copyWith(hideCategoryChips: value)),
          ),
        ]),
        _Group('Data & Backup', [
          _Choice<BackupInterval>(
            'Automatic Backups',
            settings.autoBackupInterval,
            const {
              BackupInterval.off: 'Off',
              BackupInterval.daily: 'Daily',
              BackupInterval.weekly: 'Weekly',
            },
            (value) => edit((s) => s.copyWith(autoBackupInterval: value)),
          ),
          ListTile(
            title: const Text('Back Up Now'),
            onTap: () => reportAction(context, () async {
              final service = ref.read(libraryBackupServiceProvider);
              final file = await service.createBackup();
              final count = (await service.listBackups()).length;
              if (context.mounted) {
                notice(
                  context,
                  'Saved ${p.basename(file.path)} ($count backups).',
                );
              }
            }),
          ),
          ListTile(
            title: const Text('Share Latest Backup'),
            onTap: () => reportAction(context, () async {
              final service = ref.read(libraryBackupServiceProvider);
              final files = await service.listBackups();
              final file =
                  files.firstOrNull?.file ?? await service.createBackup();
              if (!context.mounted) return;
              final box = context.findRenderObject();
              final origin = box is RenderBox && box.hasSize
                  ? box.localToGlobal(Offset.zero) & box.size
                  : null;
              await SharePlus.instance.share(
                ShareParams(
                  files: [XFile(file.path, mimeType: 'application/json')],
                  sharePositionOrigin: origin,
                ),
              );
            }),
          ),
          ListTile(
            title: const Text('Restore Backup'),
            onTap: () =>
                _restore(context, ref.read(libraryBackupServiceProvider)),
          ),
        ]),
        _Group('Downloads & Local Music', [
          ListTile(
            title: const Text('Scan Device Music'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => scanDevice(context, ref),
          ),
          ListTile(
            title: const Text('Download Storage'),
            subtitle: Text(
              storage.when(
                data: storageLabel,
                loading: () => 'Calculating…',
                error: (_, _) => 'Unavailable',
              ),
            ),
          ),
          ListTile(
            title: const Text('Clear Stream Cache'),
            onTap: () => reportAction(context, () async {
              await (await ref.read(databaseProvider.future))
                  .clearStreamCache();
              if (context.mounted) notice(context, 'Stream cache cleared.');
            }),
          ),
          ListTile(
            title: const Text('Clear Lyrics Cache'),
            onTap: () => reportAction(context, () async {
              await (await ref.read(databaseProvider.future))
                  .clearLyricsCache();
              if (context.mounted) notice(context, 'Lyrics cache cleared.');
            }),
          ),
        ]),
        _Group('Me & U', [
          ListTile(
            title: const Text('Relay WebSocket URL'),
            subtitle: Text(
              settings.roomRelayUrl.isEmpty
                  ? 'Not configured'
                  : settings.roomRelayUrl,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final relay = await showDialog<String>(
                context: context,
                builder: (_) => _RelayEditor(settings.roomRelayUrl),
              );
              if (context.mounted && relay != null) {
                edit((s) => s.copyWith(roomRelayUrl: relay));
              }
            },
          ),
        ]),
        const _Group('About Meusic', [
          ListTile(
            leading: ArtworkImage(source: MeusicAssets.appIcon, size: 52),
            title: Text('Meusic'),
            subtitle: Text('Me & U & Music\nVersion 0.1.0'),
            isThreeLine: true,
          ),
        ]),
      ],
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.title, this.items);
  final String title;
  final List<Widget> items;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionHeader(title),
      Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(18),
        child: Column(
          children: [
            for (final (i, item) in items.indexed) ...[
              if (i != 0) const Divider(height: 1, indent: 16, endIndent: 16),
              item,
            ],
          ],
        ),
      ),
    ],
  );
}

class _Choice<T> extends StatelessWidget {
  const _Choice(this.title, this.selected, this.choices, this.change);
  final String title;
  final T selected;
  final Map<T, String> choices;
  final ValueChanged<T> change;
  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(title),
    subtitle: Text(choices[selected] ?? ''),
    trailing: const Icon(Icons.chevron_right),
    onTap: () async {
      final option = await showDialog<T>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(title),
          children: [
            for (final entry in choices.entries)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, entry.key),
                child: Row(
                  children: [
                    Expanded(child: Text(entry.value)),
                    if (entry.key == selected) const Icon(Icons.check),
                  ],
                ),
              ),
          ],
        ),
      );
      if (context.mounted && option != null) change(option);
    },
  );
}

class _RelayEditor extends StatefulWidget {
  const _RelayEditor(this.current);
  final String current;
  @override
  State<_RelayEditor> createState() => _RelayEditorState();
}

class _RelayEditorState extends State<_RelayEditor> {
  late final _input = TextEditingController(text: widget.current);
  String? _error;
  void _save() {
    final value = _input.text.trim();
    if (value.isEmpty) {
      Navigator.pop(context, '');
      return;
    }
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.host.isEmpty ||
        !const {'ws', 'wss'}.contains(uri.scheme) ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      setState(() => _error = 'Enter a valid ws:// or wss:// URL.');
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Relay WebSocket URL'),
    content: TextField(
      controller: _input,
      keyboardType: TextInputType.url,
      onSubmitted: (_) => _save(),
      decoration: InputDecoration(
        errorText: _error,
        hintText: 'wss://your-relay.example.com/ws',
      ),
    ),
    actions: [
      if (widget.current.isNotEmpty)
        TextButton(
          onPressed: () =>
              Navigator.pop(context, MeusicSettings.defaultRoomRelayUrl),
          child: const Text('Clear'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}
