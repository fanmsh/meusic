enum TrackSource { ytMusic, local, offlineDownload }

typedef JsonMap = Map<String, Object?>;

class ArtistRef {
  const ArtistRef({required this.name, this.id});
  final String? id;
  final String name;

  factory ArtistRef.fromJson(JsonMap json) =>
      ArtistRef(id: json['id'] as String?, name: json['name'] as String);

  JsonMap toJson() => {'id': id, 'name': name};

  ArtistRef copyWith({Object? id = _unchanged, String? name}) => ArtistRef(
    id: identical(id, _unchanged) ? this.id : id as String?,
    name: name ?? this.name,
  );

  @override
  bool operator ==(Object other) =>
      other is ArtistRef &&
      other.id == id &&
      (id != null || other.name == name);

  @override
  int get hashCode => id?.hashCode ?? name.hashCode;
}

class AlbumRef {
  const AlbumRef({required this.title, this.id, this.artworkUrl});
  final String? id;
  final String title;
  final String? artworkUrl;

  factory AlbumRef.fromJson(JsonMap json) => AlbumRef(
    id: json['id'] as String?,
    title: json['title'] as String,
    artworkUrl: json['artworkUrl'] as String?,
  );

  JsonMap toJson() => {'id': id, 'title': title, 'artworkUrl': artworkUrl};

  AlbumRef copyWith({
    Object? id = _unchanged,
    String? title,
    Object? artworkUrl = _unchanged,
  }) => AlbumRef(
    id: identical(id, _unchanged) ? this.id : id as String?,
    title: title ?? this.title,
    artworkUrl: identical(artworkUrl, _unchanged)
        ? this.artworkUrl
        : artworkUrl as String?,
  );

  @override
  bool operator ==(Object other) =>
      other is AlbumRef &&
      other.id == id &&
      (id != null || other.title == title);

  @override
  int get hashCode => id?.hashCode ?? title.hashCode;
}

const _unchanged = Object();

class Track {
  Track({
    required this.id,
    required this.source,
    required this.title,
    Iterable<ArtistRef> artists = const [],
    this.album,
    this.durationMs,
    this.artworkUrl,
    this.localUri,
    this.isExplicit = false,
    this.isVideo = false,
  }) : artists = List.unmodifiable(artists);

  final String id, title;
  final TrackSource source;
  final List<ArtistRef> artists;
  final AlbumRef? album;
  final int? durationMs;
  final String? artworkUrl, localUri;
  final bool isExplicit, isVideo;

  List<ArtistRef> openableArtists() {
    final names = <String>{};
    return [
      for (final artist in artists)
        if (artist.id?.trim() case final id?
            when id.isNotEmpty && names.add(artist.name.trim().toLowerCase()))
          artist.copyWith(id: id),
    ];
  }

  factory Track.fromJson(JsonMap json) => Track(
    id: json['id'] as String,
    source: TrackSource.values.byName(json['source'] as String),
    title: json['title'] as String,
    artists: (json['artists'] as List<Object?>? ?? const []).map(
      (artist) => ArtistRef.fromJson(artist as JsonMap),
    ),
    album: switch (json['album']) {
      final JsonMap album => AlbumRef.fromJson(album),
      _ => null,
    },
    durationMs: json['durationMs'] as int?,
    artworkUrl: json['artworkUrl'] as String?,
    localUri: json['localUri'] as String?,
    isExplicit: json['isExplicit'] as bool? ?? false,
    isVideo: json['isVideo'] as bool? ?? false,
  );

  JsonMap toJson() => {
    'id': id,
    'source': source.name,
    'title': title,
    'artists': artists.map((artist) => artist.toJson()).toList(),
    'album': album?.toJson(),
    'durationMs': durationMs,
    'artworkUrl': artworkUrl,
    'localUri': localUri,
    'isExplicit': isExplicit,
    'isVideo': isVideo,
  };

  Track copyWith({
    String? id,
    TrackSource? source,
    String? title,
    Iterable<ArtistRef>? artists,
    Object? album = _unchanged,
    Object? durationMs = _unchanged,
    Object? artworkUrl = _unchanged,
    Object? localUri = _unchanged,
    bool? isExplicit,
    bool? isVideo,
  }) => Track(
    id: id ?? this.id,
    source: source ?? this.source,
    title: title ?? this.title,
    artists: artists ?? this.artists,
    album: identical(album, _unchanged) ? this.album : album as AlbumRef?,
    durationMs: identical(durationMs, _unchanged)
        ? this.durationMs
        : durationMs as int?,
    artworkUrl: identical(artworkUrl, _unchanged)
        ? this.artworkUrl
        : artworkUrl as String?,
    localUri: identical(localUri, _unchanged)
        ? this.localUri
        : localUri as String?,
    isExplicit: isExplicit ?? this.isExplicit,
    isVideo: isVideo ?? this.isVideo,
  );

  @override
  bool operator ==(Object other) => other is Track && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
