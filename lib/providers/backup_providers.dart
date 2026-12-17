import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/backup/library_backup_service.dart';
import 'core_providers.dart';
import 'library_providers.dart';

final libraryBackupServiceProvider = Provider<LibraryBackupService>((ref) {
  return LibraryBackupService(
    database: () => ref.read(databaseProvider.future),
    readSettings: () => ref.read(settingsProvider),
    updateSettings: (change) async {
      final controller = ref.read(settingsProvider.notifier);
      await controller.hydrated;
      if (!ref.mounted) return;
      controller.update(change);
      await controller.persisted;
    },
    onRestore: () {
      if (!ref.mounted) return;
      ref.invalidate(libraryProvider);
      ref.invalidate(userPlaylistsProvider);
      ref.invalidate(userPlaylistEntriesProvider);
      ref.invalidate(localTracksProvider);
    },
  );
});

final startupBackupProvider = FutureProvider<void>((ref) async {
  await ref.read(settingsProvider.notifier).hydrated;
  if (!ref.mounted) return;
  try {
    await ref.read(libraryBackupServiceProvider).runAutoBackupIfDue();
  } catch (_) {
    // The next launch can retry a failed automatic backup.
  }
});
