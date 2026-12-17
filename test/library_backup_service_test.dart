import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meusic/data/backup/library_backup_service.dart';
import 'package:meusic/data/db/meusic_database.dart';
import 'package:meusic/data/models/playlist_models.dart';
import 'package:meusic/data/models/settings_models.dart';
import 'package:meusic/data/models/track.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final start = DateTime.utc(2026, 12, 17);
  late DateTime now;
  late Directory dir;
  late MeusicDatabase db;
  late MeusicSettings settings;
  late LibraryBackupService service;

  Future<MeusicDatabase> open(String filename) => MeusicDatabase.open(
    factory: databaseFactoryFfi,
    path: p.join(dir.path, filename),
  );

  LibraryBackupService forDatabase(MeusicDatabase database) =>
      LibraryBackupService(
        database: () async => database,
        readSettings: () => settings,
        updateSettings: (change) async => settings = change(settings),
        documentsDirectory: () async => dir,
        now: () => now,
      );

  setUp(() async {
    now = start;
    dir = await Directory.systemTemp.createTemp('meusic-backup-test-');
    db = await open('source.db');
    settings = MeusicSettings();
    service = forDatabase(db);
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test(
    'exports safe metadata and restores library data idempotently',
    () async {
      const stream = 'https://example.googlevideo.com/videoplayback?sig=secret';
      final song = Track(
        id: 'song',
        title: 'A song',
        source: TrackSource.ytMusic,
        artworkUrl: 'https://i.ytimg.com/vi/song/hqdefault.jpg',
        localUri: stream,
        album: const AlbumRef(title: 'Album', artworkUrl: stream),
      );
      final local = Track(
        id: 'local',
        title: 'Local song',
        source: TrackSource.local,
        localUri: 'content://media/external/audio/media/42',
      );
      await db.setFavorite(song, addedAt: start);
      await db.savePlaylist(
        UserPlaylist(
          id: 'playlist',
          name: 'Test list',
          createdAt: start,
          updatedAt: start,
        ),
      );
      await db.appendPlaylistTrack(
        'playlist',
        local,
        entryId: 'first',
        now: start,
      );
      await db.appendPlaylistTrack(
        'playlist',
        song,
        entryId: 'second',
        now: start,
      );
      await db.saveListenEvent(
        ListenEvent(id: 'event', track: song, startedAt: start, heardMs: 24000),
      );
      await db.saveStreamCache(
        StreamCacheEntry(
          cacheKey: 'cached',
          videoId: song.id,
          url: Uri.parse(stream),
          clientName: 'client',
          fetchedAt: start,
          expiresAt: start,
          headers: const {'Authorization': 'Bearer test-access-token'},
        ),
      );
      await db.saveDownload(
        DownloadRecord(
          track: song,
          status: DownloadStatus.completed,
          createdAt: start,
          filePath: 'downloaded-track.mp4',
        ),
      );
      settings = MeusicSettings(
        themeMode: AppThemeMode.oled,
        speedDialEnabled: true,
        skipSilence: true,
        playbackPitch: 1.25,
        crossfadeSeconds: 6,
        equalizerEnabled: true,
        equalizerPreset: 'rock',
        equalizerBandGainsDb: const [4.5, 2.0, -1.5, 2.5, 4.0],
        roomRelayUrl: 'wss://relay.example/ws?token=relay-secret',
      );

      final file = await service.createBackup();
      expect(p.basename(p.dirname(file.path)), 'meusic_backups');
      final raw = await file.readAsString();
      for (final secret in [
        'googleServerClientId',
        'SAPISID',
        'SAPISIDHASH',
        'meusic_auth_encrypted',
        'relay-secret',
        'test-access-token',
        'googlevideo.com',
        'downloaded-track.mp4',
      ]) {
        expect(raw, isNot(contains(secret)));
      }
      final json = jsonDecode(raw) as JsonMap;
      expect(json['version'], 1);

      final restored = await open('restored.db');
      addTearDown(restored.close);
      settings = MeusicSettings();
      final target = forDatabase(restored);
      expect(await target.restoreBackup(file), 5);
      expect(await target.restoreBackup(file), 5);
      expect((await restored.getFavorites()).single.addedAt, start);
      expect(
        (await restored.getFavorites()).single.track.artworkUrl,
        song.artworkUrl,
      );
      expect((await restored.getPlaylists()).single.name, 'Test list');
      final entries = await restored.getPlaylistEntries('playlist');
      expect(entries.map((entry) => entry.entryId), ['first', 'second']);
      expect(entries.first.track.localUri, local.localUri);
      expect((await restored.getRecentHistory()).single.heardMs, 24000);
      expect(await restored.getDownloads(), isEmpty);
      expect(settings.themeMode, AppThemeMode.oled);
      expect(settings.speedDialEnabled, isTrue);
      expect(settings.skipSilence, isTrue);
      expect(settings.playbackPitch, 1.25);
      expect(settings.crossfadeSeconds, 6);
      expect(settings.equalizerEnabled, isTrue);
      expect(settings.equalizerPreset, 'rock');
      expect(settings.equalizerBandGainsDb, const [4.5, 2.0, -1.5, 2.5, 4.0]);
    },
  );

  test('keeps the ten newest JSON snapshots', () async {
    final written = <File>[];
    for (var i = 0; i < 12; i++) {
      now = start.add(Duration(minutes: i));
      written.add(await service.createBackup());
    }
    final backups = await service.listBackups();
    expect(
      backups.map((item) => item.file.path),
      written.skip(2).toList().reversed.map((file) => file.path),
    );
    expect(await written.first.exists(), isFalse);
    expect(await written[1].exists(), isFalse);
    expect(backups.first.size, greaterThan(0));
  });

  test(
    'rejects unsupported and malformed snapshots before changing data',
    () async {
      final file = File(p.join(dir.path, 'invalid.json'));
      await file.writeAsString('{"version":2}');
      await expectLater(service.restoreBackup(file), throwsFormatException);
      await file.writeAsString('{"version":1,"createdAt":"2026-12-17"}');
      await expectLater(service.restoreBackup(file), throwsFormatException);
      expect(await db.getFavorites(), isEmpty);
      expect(await db.getPlaylists(), isEmpty);
    },
  );

  test(
    'automatic backups are serialized and honor daily and weekly intervals',
    () async {
      expect(await service.runAutoBackupIfDue(), isFalse);
      settings = settings.copyWith(autoBackupInterval: BackupInterval.daily);
      expect(
        await Future.wait([
          service.runAutoBackupIfDue(),
          service.runAutoBackupIfDue(),
        ]),
        [true, false],
      );
      expect(settings.lastAutoBackupMs, start.millisecondsSinceEpoch);
      now = start.add(const Duration(hours: 23, minutes: 59));
      expect(await service.runAutoBackupIfDue(), isFalse);
      now = start.add(const Duration(days: 1));
      expect(await service.runAutoBackupIfDue(), isTrue);
      settings = settings.copyWith(autoBackupInterval: BackupInterval.weekly);
      now = start.add(const Duration(days: 7));
      expect(await service.runAutoBackupIfDue(), isFalse);
      now = start.add(const Duration(days: 8));
      expect(await service.runAutoBackupIfDue(), isTrue);
      expect(await service.listBackups(), hasLength(3));
      expect(
        MeusicSettings.fromJson(settings.toJson()).lastAutoBackupMs,
        now.millisecondsSinceEpoch,
      );
      expect(
        settings.copyWith(lastAutoBackupMs: null).lastAutoBackupMs,
        isNull,
      );
    },
  );
}
