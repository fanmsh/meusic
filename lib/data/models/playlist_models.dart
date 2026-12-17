import 'track.dart';

class UserPlaylist {
  const UserPlaylist({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    this.description,
    this.artworkPath,
  });
  final String id, name;
  final String? description, artworkPath;
  final DateTime createdAt, updatedAt;
}

class PlaylistEntry {
  const PlaylistEntry({
    required this.entryId,
    required this.playlistId,
    required this.track,
    required this.position,
    required this.addedAt,
  });
  final String entryId, playlistId;
  final Track track;
  final int position;
  final DateTime addedAt;
}

enum DownloadStatus { queued, downloading, paused, completed, failed }

class DownloadRecord {
  const DownloadRecord({
    required this.track,
    required this.status,
    required this.createdAt,
    this.filePath,
    this.artworkPath,
    this.progress = 0,
    this.bytesDownloaded = 0,
    this.totalBytes,
    this.mimeType,
  });
  final Track track;
  String get trackId => track.id;
  final DownloadStatus status;
  final String? filePath, artworkPath, mimeType;
  final double progress;
  final int bytesDownloaded;
  final int? totalBytes;
  final DateTime createdAt;
}

class ListenEvent {
  const ListenEvent({
    required this.id,
    required this.track,
    required this.startedAt,
    required this.heardMs,
  });
  final String id;
  final Track track;
  final DateTime startedAt;
  final int heardMs;
}

class ArtistListeningStats {
  const ArtistListeningStats({
    required this.artist,
    required this.listenCount,
    required this.heardMs,
  });
  final ArtistRef artist;
  final int listenCount, heardMs;
}

class ListeningStatsSummary {
  ListeningStatsSummary({
    required this.listenCount,
    required this.heardMs,
    Iterable<ArtistListeningStats> topArtists = const [],
  }) : topArtists = List.unmodifiable(topArtists);
  final int listenCount, heardMs;
  final List<ArtistListeningStats> topArtists;
}

class HomeSectionPref {
  const HomeSectionPref({
    required this.sectionId,
    required this.position,
    this.visible = true,
  });
  final String sectionId;
  final int position;
  final bool visible;

  factory HomeSectionPref.fromJson(JsonMap json) => HomeSectionPref(
    sectionId: json['sectionId'] as String,
    position: json['position'] as int,
    visible: json['visible'] as bool? ?? true,
  );
  JsonMap toJson() => {
    'sectionId': sectionId,
    'position': position,
    'visible': visible,
  };
}
