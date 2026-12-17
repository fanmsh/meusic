import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/utils/result.dart';
import '../db/meusic_database.dart';
import '../innertube/json_read.dart';
import '../models/track.dart';

class LocalAudioService {
  LocalAudioService(
    this._db, {
    MethodChannel? channel,
    Future<bool> Function()? requestPermission,
  }) : _channel = channel ?? const MethodChannel('com.meusic.app/local_audio'),
       _requestPermission = requestPermission ?? _permission;
  final MeusicDatabase _db;
  final MethodChannel _channel;
  final Future<bool> Function() _requestPermission;
  final _albumUris = <String, String>{};

  static Future<bool> _permission() async {
    if (await Permission.audio.isGranted ||
        await Permission.storage.isGranted) {
      return true;
    }
    if ((await Permission.audio.request()).isGranted) return true;
    return (await Permission.storage.request()).isGranted;
  }

  Future<Result<List<Track>>> scan() async {
    try {
      if (!await _requestPermission()) {
        return const Result.failure(
          PermissionFailure('Media access is not granted.'),
        );
      }
      final result =
          await _channel.invokeListMethod<Object?>('scanAudio') ?? const [];
      final tracks = <Track>[];
      for (final raw in result) {
        final row = object(raw);
        final address = string(row['contentUri']);
        final uri = Uri.tryParse(address ?? '');
        final id = number(row['id'])?.toInt().toString() ?? string(row['id']);
        final title = string(row['title']);
        if (id == null ||
            address == null ||
            uri?.scheme != 'content' ||
            title == null) {
          continue;
        }
        final artist = string(row['artist']);
        final album = string(row['album']);
        final albumId = number(row['albumId'])?.toInt();
        final track = Track(
          id: 'LOCAL:$id',
          source: TrackSource.local,
          title: title,
          artists: [
            if (artist != null && artist != '<unknown>')
              ArtistRef(name: artist),
          ],
          album: album == null || album == '<unknown>'
              ? null
              : AlbumRef(
                  title: album,
                  id: albumId == null ? null : 'LOCALALBUM:$albumId',
                ),
          durationMs: number(row['durationMs'])?.toInt(),
          localUri: address,
        );
        if (string(row['albumArtUri']) case final String art) {
          _albumUris[track.id] = art;
        }
        await _db.upsertTrack(track);
        tracks.add(track);
      }
      return Result.success(List.unmodifiable(tracks));
    } on PlatformException catch (e) {
      return Result.failure(
        e.code == 'permission_denied'
            ? const PermissionFailure('Media access is not granted.')
            : const UnavailableFailure('Could not scan local audio.'),
      );
    } on Exception {
      return const Result.failure(
        UnavailableFailure('Local audio is unavailable.'),
      );
    }
  }

  Future<Uint8List?> getAlbumArtBytes(Track track, {String? artworkUri}) async {
    if (track.source != TrackSource.local || track.localUri == null) {
      return null;
    }
    try {
      final cachedUri = _albumUris[track.id];
      // Reopened libraries do not have the scan's in-memory URI map.
      final albumId =
          (track.album?.id ??
                  (artworkUri == null && cachedUri == null
                      ? (await _db.getTrack(track.id))?.album?.id
                      : null))
              ?.split(':')
              .last;
      final albumArtUri =
          artworkUri ??
          cachedUri ??
          (albumId == null
              ? null
              : 'content://media/external/audio/albumart/$albumId');
      return await _channel.invokeMethod<Uint8List>('getAlbumArtBytes', {
        'contentUri': track.localUri,
        'albumArtUri': albumArtUri,
      });
    } on Exception {
      return null;
    }
  }
}
