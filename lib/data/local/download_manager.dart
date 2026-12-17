import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/utils/result.dart';
import '../db/meusic_database.dart';
import '../innertube/ytmusic_repository.dart';
import '../models/playlist_models.dart';
import '../models/settings_models.dart';
import '../models/track.dart';
import '../streaming/stream_resolver.dart';

class DownloadManager {
  DownloadManager(
    this._resolver,
    this._db,
    this._http, {
    Future<Directory> Function()? documents,
  }) : _documents = documents ?? getApplicationDocumentsDirectory;
  final StreamResolver _resolver;
  final MeusicDatabase _db;
  final Dio _http;
  final Future<Directory> Function() _documents;
  final _updates = StreamController<DownloadRecord>.broadcast();
  final _active =
      <String, ({CancelToken token, Future<Result<DownloadRecord>> future})>{};
  Stream<DownloadRecord> get progress => _updates.stream;

  Future<Result<DownloadRecord>> download(Track track) {
    if (_active[track.id] case final job?) return job.future;
    final token = CancelToken();
    final future = _download(
      track,
      token,
    ).whenComplete(() => _active.remove(track.id));
    _active[track.id] = (token: token, future: future);
    return future;
  }

  Future<Result<DownloadRecord>> _download(
    Track track,
    CancelToken token,
  ) async {
    if (track.source != TrackSource.ytMusic) {
      return const Result.failure(
        UnavailableFailure('Only catalog tracks can be downloaded.'),
      );
    }
    File? audio, artwork, finalAudio, finalArt;
    var committed = false;
    var created = DateTime.now();
    var bytes = 0;
    int? total;
    String? mime;
    DownloadRecord record(DownloadStatus status, {String? file, String? art}) =>
        DownloadRecord(
          track: track,
          createdAt: created,
          status: status,
          filePath: file,
          artworkPath: art,
          bytesDownloaded: bytes,
          totalBytes: total,
          mimeType: mime,
          progress: status == DownloadStatus.completed
              ? 1
              : total != null && total! > 0
              ? (bytes / total!).clamp(0.0, 1.0)
              : 0,
        );
    Future<DownloadRecord> save(
      DownloadStatus status, {
      String? file,
      String? art,
    }) async {
      final next = record(status, file: file, art: art);
      await _db.saveDownload(next);
      if (!_updates.isClosed) _updates.add(next);
      return next;
    }

    try {
      final existing = await _db.getDownload(track.id);
      if (existing?.status == DownloadStatus.completed &&
          existing?.filePath != null &&
          await File(existing!.filePath!).exists()) {
        return Result.success(existing);
      }
      created = existing?.createdAt ?? created;
      await save(DownloadStatus.queued);
      final result = await _resolver.resolve(track, quality: AudioQuality.high);
      if (token.isCancelled) throw token.cancelError!;
      final lease = result.fold((value) => value, (error) => throw error);
      if (lease.isLocal) {
        throw const UnavailableFailure('A remote audio stream is required.');
      }
      mime = lease.mimeType;
      final directory = await Directory(
        p.join((await _documents()).path, 'meusic_downloads'),
      ).create(recursive: true);
      final id = RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(track.id)
          ? track.id
          : base64Url.encode(utf8.encode(track.id)).replaceAll('=', '');
      final ext = mime?.startsWith('audio/webm') == true
          ? 'webm'
          : mime?.startsWith('audio/ogg') == true
          ? 'ogg'
          : 'm4a';
      final path = p.join(directory.path, '$id.$ext');
      audio = File('$path.part');
      await save(DownloadStatus.downloading);
      final stopwatch = Stopwatch()..start();
      await _http.downloadUri(
        lease.url,
        audio.path,
        cancelToken: token,
        options: Options(headers: lease.headers),
        onReceiveProgress: (value, count) {
          bytes = value;
          total = count > 0 ? count : null;
          if (stopwatch.elapsedMilliseconds >= 200 && !_updates.isClosed) {
            _updates.add(record(DownloadStatus.downloading));
            stopwatch.reset();
          }
        },
      );
      bytes = await audio.length();
      if (bytes == 0) {
        throw const UnavailableFailure('Downloaded audio was empty.');
      }
      final art = Uri.tryParse(track.artworkUrl ?? '');
      if (art != null && art.scheme == 'https' && art.host.isNotEmpty) {
        artwork = File(p.join(directory.path, '$id.jpg.part'));
        try {
          final result = await _http.downloadUri(
            art,
            artwork.path,
            cancelToken: token,
          );
          if (result.headers.value('content-type')?.startsWith('image/') ==
              true) {
            finalArt = await artwork.rename(p.join(directory.path, '$id.jpg'));
          }
        } on DioException catch (e) {
          if (CancelToken.isCancel(e)) rethrow;
        }
      }
      if (token.isCancelled) throw token.cancelError!;
      finalAudio = await audio.rename(path);
      final done = await save(
        DownloadStatus.completed,
        file: finalAudio.path,
        art: finalArt?.path,
      );
      committed = true;
      return Result.success(done);
    } on Exception catch (e) {
      try {
        await save(
          token.isCancelled ? DownloadStatus.paused : DownloadStatus.failed,
        );
      } on Exception {
        // Preserve the initial failure if storage is also unavailable.
      }
      return Result.failure(
        token.isCancelled
            ? const UnavailableFailure('Download cancelled.')
            : requestFailure(e),
      );
    } finally {
      await _remove(audio);
      await _remove(artwork);
      if (!committed) {
        await _remove(finalAudio);
        await _remove(finalArt);
      }
    }
  }

  void cancel(String trackId) => _active[trackId]?.token.cancel();
  Future<Result<DownloadRecord>> retry(Track track) => download(track);

  Future<void> delete(String trackId) async {
    final active = _active[trackId];
    active?.token.cancel();
    await active?.future;
    final record = await _db.getDownload(trackId);
    for (final path in [record?.filePath, record?.artworkPath]) {
      if (path != null) await _remove(File(path));
    }
    await _db.removeDownload(trackId);
  }

  Future<int> storageSize() async {
    var bytes = 0;
    for (final record in await _db.getDownloads(
      status: DownloadStatus.completed,
    )) {
      for (final path in [record.filePath, record.artworkPath]) {
        if (path != null) {
          try {
            bytes += await File(path).length();
          } on FileSystemException {
            /* Missing file. */
          }
        }
      }
    }
    return bytes;
  }

  Future<void> dispose() async {
    final jobs = _active.values.toList();
    for (final job in jobs) {
      job.token.cancel();
    }
    await Future.wait(jobs.map((job) => job.future));
    await _updates.close();
  }

  static Future<void> _remove(File? file) async {
    try {
      if (file != null && await file.exists()) await file.delete();
    } on FileSystemException {
      // A cleanup failure should not mask the transfer result.
    }
  }
}
