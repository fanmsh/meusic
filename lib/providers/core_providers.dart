import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/db/meusic_database.dart';
import '../data/innertube/innertube_client.dart';
import '../data/innertube/ytmusic_repository.dart';
import '../data/local/download_manager.dart';
import '../data/local/local_audio_service.dart';
import '../data/lyrics/lyrics_providers.dart';
import '../data/lyrics/lyrics_repository.dart';
import '../data/models/settings_models.dart';
import '../data/streaming/stream_resolver.dart';

final sharedPreferencesProvider = FutureProvider<SharedPreferences>(
  (ref) => SharedPreferences.getInstance(),
);

final databaseProvider = FutureProvider<MeusicDatabase>((ref) async {
  final database = await MeusicDatabase.open();
  if (!ref.mounted) {
    await database.close();
    throw StateError('Database provider disposed.');
  }
  ref.onDispose(() => unawaited(database.close()));
  return database;
});

Dio _http(Ref ref) {
  final client = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 12),
      sendTimeout: const Duration(seconds: 8),
    ),
  );
  ref.onDispose(() => client.close(force: true));
  return client;
}

final httpProvider = Provider<Dio>(_http);
final cdnHttpProvider = Provider<Dio>(_http);
final lyricsHttpProvider = Provider<Dio>(_http);

final innerTubeProvider = FutureProvider<InnerTubeClient>((ref) async {
  final http = ref.watch(httpProvider);
  return InnerTubeClient(
    http,
    await ref.watch(sharedPreferencesProvider.future),
  );
});

final catalogRepositoryProvider = FutureProvider<YtMusicRepository>(
  (ref) async => YtMusicRepository(await ref.watch(innerTubeProvider.future)),
);

final streamResolverProvider = FutureProvider<StreamResolver>((ref) async {
  final db = ref.watch(databaseProvider.future);
  final api = ref.watch(innerTubeProvider.future);
  final cdn = ref.watch(cdnHttpProvider);
  return StreamResolver(await api, await db, cdn);
});

final localAudioServiceProvider = FutureProvider<LocalAudioService>(
  (ref) async => LocalAudioService(await ref.watch(databaseProvider.future)),
);

final downloadManagerProvider = FutureProvider<DownloadManager>((ref) async {
  final db = ref.watch(databaseProvider.future);
  final resolver = ref.watch(streamResolverProvider.future);
  final http = ref.watch(cdnHttpProvider);
  final manager = DownloadManager(await resolver, await db, http);
  if (!ref.mounted) {
    await manager.dispose();
    throw StateError('Download manager provider disposed.');
  }
  ref.onDispose(() => unawaited(manager.dispose()));
  return manager;
});

final lyricsRepositoryProvider = FutureProvider<LyricsRepository>((ref) async {
  final db = ref.watch(databaseProvider.future);
  final api = ref.watch(innerTubeProvider.future);
  final http = ref.watch(lyricsHttpProvider);
  return LyricsRepository(await db, [
    LyricsPlusProvider(http),
    UnisonLyricsProvider(http),
    LrclibProvider(http),
    YouTubeMusicLyricsProvider(await api),
  ]);
});

final settingsProvider = NotifierProvider<SettingsController, MeusicSettings>(
  SettingsController.new,
);

class SettingsController extends Notifier<MeusicSettings> {
  static const storageKey = 'meusic_settings_v1';
  Future<void> hydrated = Future.value();
  Future<void> _writes = Future.value();
  Future<void> get persisted => _writes;
  final _pending = <MeusicSettings Function(MeusicSettings)>[];
  bool _ready = false;

  @override
  MeusicSettings build() {
    hydrated = _hydrate();
    return MeusicSettings();
  }

  Future<void> _hydrate() async {
    MeusicSettings? saved;
    try {
      final prefs = await ref.read(sharedPreferencesProvider.future);
      final data = prefs.getString(storageKey);
      if (data != null) {
        saved = MeusicSettings.fromJson(
          jsonDecode(data) as Map<String, Object?>,
        );
      }
    } on Exception {
      // A failed or corrupt read must not block startup.
    } on TypeError {
      // Ignore a value with the wrong stored shape.
    }
    if (!ref.mounted) return;
    _ready = true;
    final pending = List.of(_pending);
    _pending.clear();
    if (saved != null) {
      state = pending.fold(saved, (settings, change) => change(settings));
    }
    if (pending.isNotEmpty) _persist(state);
  }

  void update(MeusicSettings Function(MeusicSettings) change) {
    state = change(state);
    if (_ready) {
      _persist(state);
    } else {
      _pending.add(change);
    }
  }

  void _persist(MeusicSettings settings) {
    final data = jsonEncode(settings.toJson());
    _writes = _writes.then((_) async {
      if (!ref.mounted) return;
      try {
        final prefs = await ref.read(sharedPreferencesProvider.future);
        await prefs.setString(storageKey, data);
      } on Exception {
        // Leave the in-memory preference available if storage fails.
      }
    });
  }
}
