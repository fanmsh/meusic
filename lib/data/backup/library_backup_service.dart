import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../db/meusic_database.dart';
import '../models/playlist_models.dart';
import '../models/settings_models.dart';
import '../models/track.dart';

typedef SavedBackup = ({File file, DateTime createdAt, int size});

class LibraryBackupService {
  LibraryBackupService({
    required this.database,
    required this.readSettings,
    required this.updateSettings,
    Future<Directory> Function()? documentsDirectory,
    DateTime Function()? now,
    this.onRestore,
  }) : _documentsDirectory =
           documentsDirectory ?? getApplicationDocumentsDirectory,
       _now = now ?? DateTime.now;

  final Future<MeusicDatabase> Function() database;
  final MeusicSettings Function() readSettings;
  final Future<void> Function(MeusicSettings Function(MeusicSettings))
  updateSettings;
  final Future<Directory> Function() _documentsDirectory;
  final DateTime Function() _now;
  final void Function()? onRestore;
  Future<void> _operations = Future.value();

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _operations.then((_) => action());
    _operations = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<Directory> _directory() async =>
      Directory(p.join((await _documentsDirectory()).path, 'meusic_backups'));

  Future<File> createBackup() => _serialize(() => _createBackup(_now()));

  Future<File> _createBackup(DateTime now) async {
    final db = await database();
    final data = await db.readLibraryBackup();
    final snapshot = <String, Object?>{
      'version': 1,
      'createdAt': now.toUtc().toIso8601String(),
      'favorites': [
        for (final record in data.favorites)
          {
            'track': _safeTrack(record.track).toJson(),
            'addedAt': _ms(record.addedAt),
          },
      ],
      'playlists': [
        for (final (:playlist, :entries) in data.playlists)
          {
            'id': playlist.id,
            'name': playlist.name,
            'description': playlist.description,
            'artworkPath': _localReference(playlist.artworkPath),
            'createdAt': _ms(playlist.createdAt),
            'updatedAt': _ms(playlist.updatedAt),
            'entries': [
              for (final entry in entries)
                {
                  'id': entry.entryId,
                  'track': _safeTrack(entry.track).toJson(),
                  'position': entry.position,
                  'addedAt': _ms(entry.addedAt),
                },
            ],
          },
      ],
      'listeningHistory': [
        for (final event in data.listeningHistory)
          {
            'id': event.id,
            'track': _safeTrack(event.track).toJson(),
            'startedAt': _ms(event.startedAt),
            'heardMs': event.heardMs,
          },
      ],
      'settings': _safeSettings(readSettings().toJson()),
    };

    final directory = await (await _directory()).create(recursive: true);
    var timestamp = now.microsecondsSinceEpoch;
    File file;
    do {
      file = File(p.join(directory.path, 'meusic-backup-${timestamp++}.json'));
    } while (await file.exists());
    final temporary = File('${file.path}.tmp');
    try {
      await temporary.writeAsString(jsonEncode(snapshot), flush: true);
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
    for (final old in (await _listBackups(directory)).skip(10)) {
      await old.file.delete();
    }
    return file;
  }

  Future<List<SavedBackup>> listBackups() =>
      _serialize(() async => _listBackups(await _directory()));

  static final _filename = RegExp(r'^meusic-backup-(\d+)\.json$');

  Future<List<SavedBackup>> _listBackups(Directory directory) async {
    if (!await directory.exists()) return [];
    final backups = <SavedBackup>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final match = _filename.firstMatch(p.basename(entity.path));
      final micros = int.tryParse(match?.group(1) ?? '');
      if (micros == null) continue;
      backups.add((
        file: entity,
        createdAt: DateTime.fromMicrosecondsSinceEpoch(micros),
        size: await entity.length(),
      ));
    }
    return backups..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Future<int> restoreBackup(File file) => _serialize(() async {
    final json = _map(jsonDecode(await file.readAsString()));
    if (json['version'] != 1 ||
        DateTime.tryParse(_string(json['createdAt'])) == null) {
      throw const FormatException('Unsupported Meusic backup.');
    }
    final playlists = <PlaylistBackup>[];
    final playlistIds = <String>{};
    final entryIds = <String>{};
    for (final row in _rows(json['playlists'])) {
      final id = _string(row['id']);
      if (!playlistIds.add(id)) {
        throw const FormatException('Duplicate playlist.');
      }
      playlists.add((
        playlist: UserPlaylist(
          id: id,
          name: _string(row['name']),
          description: row['description'] as String?,
          artworkPath: _localReference(row['artworkPath'] as String?),
          createdAt: _date(row['createdAt']),
          updatedAt: _date(row['updatedAt']),
        ),
        entries: [
          for (final entry in _rows(row['entries']))
            PlaylistEntry(
              entryId: _uniqueId(entry['id'], entryIds),
              playlistId: id,
              track: _readTrack(entry['track']),
              position: _nonNegative(entry['position']),
              addedAt: _date(entry['addedAt']),
            ),
        ],
      ));
    }
    final eventIds = <String>{};
    final data = (
      favorites: [
        for (final row in _rows(json['favorites']))
          FavoriteRecord(_readTrack(row['track']), _date(row['addedAt'])),
      ],
      playlists: playlists,
      listeningHistory: [
        for (final row in _rows(json['listeningHistory']))
          ListenEvent(
            id: _uniqueId(row['id'], eventIds),
            track: _readTrack(row['track']),
            startedAt: _date(row['startedAt']),
            heardMs: _nonNegative(row['heardMs']),
          ),
      ],
    );
    final settings = MeusicSettings.fromJson(
      _safeSettings(_map(json['settings'])),
    );
    await (await database()).restoreLibraryBackup(data);
    onRestore?.call();
    await updateSettings((_) => settings);
    return data.favorites.length +
        playlists.length +
        playlists.fold<int>(0, (count, item) => count + item.entries.length) +
        data.listeningHistory.length;
  });

  Future<bool> runAutoBackupIfDue() => _serialize(() async {
    final settings = readSettings();
    final interval = switch (settings.autoBackupInterval) {
      BackupInterval.off => null,
      BackupInterval.daily => const Duration(days: 1),
      BackupInterval.weekly => const Duration(days: 7),
    };
    if (interval == null) return false;
    final now = _now();
    final last = settings.lastAutoBackupMs;
    if (last != null && _ms(now) - last < interval.inMilliseconds) return false;
    await _createBackup(now);
    await updateSettings(
      (current) => current.copyWith(lastAutoBackupMs: _ms(now)),
    );
    return true;
  });

  // Allow only known preferences, even when importing a file edited elsewhere.
  static JsonMap _safeSettings(JsonMap json) => {
    for (final key in const [
      'wifiQuality',
      'mobileQuality',
      'themeMode',
      'backgroundStyle',
      'autoplayEnabled',
      'glassEnabled',
      'reducedMotion',
      'listeningHistoryEnabled',
      'loudnessNormalization',
      'playbackSpeed',
      'skipSilence',
      'playbackPitch',
      'crossfadeSeconds',
      'equalizerEnabled',
      'equalizerPreset',
      'equalizerBandGainsDb',
      'hapticsEnabled',
      'keepScreenOn',
      'hidePlayerHandle',
      'showLyricPreview',
      'hideCategoryChips',
      'speedDialEnabled',
      'homeSections',
      'autoBackupInterval',
      'lastAutoBackupMs',
    ])
      if (json.containsKey(key)) key: json[key],
    if (json['roomRelayUrl'] case final String relay)
      if (_publicUrl(relay, const {'ws', 'wss'}) != null) 'roomRelayUrl': relay,
  };

  static String? _publicUrl(String? value, Set<String> schemes) {
    if (value == null) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !schemes.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.host == 'googlevideo.com' ||
        uri.host.endsWith('.googlevideo.com') ||
        uri.pathSegments.contains('videoplayback')) {
      return null;
    }
    return value;
  }

  static String? _localReference(String? value) {
    if (value == null) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return const {'file', 'content'}.contains(uri.scheme) ||
            (uri.scheme.isEmpty && uri.host.isEmpty) ||
            p.windows.isAbsolute(value) && !uri.hasAuthority
        ? value
        : null;
  }

  static String? _artwork(String? value) =>
      _publicUrl(value, const {'http', 'https'}) ?? _localReference(value);

  static Track _safeTrack(Track track) => track.copyWith(
    artworkUrl: _artwork(track.artworkUrl),
    album: track.album?.copyWith(artworkUrl: _artwork(track.album?.artworkUrl)),
    localUri: track.source == TrackSource.local
        ? _localReference(track.localUri)
        : null,
  );

  static Track _readTrack(Object? raw) {
    final json = _map(raw);
    _string(json['id']);
    return _safeTrack(Track.fromJson(json));
  }

  static JsonMap _map(Object? value) {
    if (value is JsonMap) return value;
    throw const FormatException('Expected a backup object.');
  }

  static Iterable<JsonMap> _rows(Object? value) {
    if (value is List<Object?>) return value.map(_map);
    throw const FormatException('Expected a list in the backup.');
  }

  static String _string(Object? value) {
    if (value is String && value.trim().isNotEmpty) return value;
    throw const FormatException('Missing backup metadata.');
  }

  static String _uniqueId(Object? value, Set<String> seen) {
    final id = _string(value);
    if (!seen.add(id)) {
      throw const FormatException('Duplicate record in backup.');
    }
    return id;
  }

  static int _nonNegative(Object? value) {
    if (value is int && value >= 0) return value;
    throw const FormatException('Invalid number in backup.');
  }

  static int _ms(DateTime value) => value.millisecondsSinceEpoch;
  static DateTime _date(Object? value) =>
      DateTime.fromMillisecondsSinceEpoch(value as int, isUtc: true);
}
