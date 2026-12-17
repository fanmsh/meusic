import 'track.dart';

enum CatalogItemKind { track, video, artist, album, playlist, mood }

enum SearchFilter { all, songs, albums, artists, playlists, videos }

class CatalogItem {
  const CatalogItem({
    required this.id,
    required this.kind,
    required this.title,
    this.subtitle,
    this.artworkUrl,
    this.browseId,
    this.params,
    this.playlistId,
    this.track,
  });

  final String id, title;
  final CatalogItemKind kind;
  final String? subtitle, artworkUrl, browseId, params, playlistId;
  final Track? track;
}

class CatalogShelf {
  CatalogShelf({
    required this.title,
    required Iterable<CatalogItem> items,
    this.subtitle,
    this.browseId,
    this.params,
  }) : items = List.unmodifiable(items);
  final String title;
  final String? subtitle, browseId, params;
  final List<CatalogItem> items;
}

class CatalogChip {
  const CatalogChip({
    required this.title,
    required this.browseId,
    this.params,
    this.selected = false,
  });

  final String title, browseId;
  final String? params;
  final bool selected;
}

class BrowsePage {
  BrowsePage({
    Iterable<CatalogShelf> shelves = const [],
    Iterable<CatalogChip> chips = const [],
    this.continuationToken,
  }) : shelves = List.unmodifiable(shelves),
       chips = List.unmodifiable(chips);
  final List<CatalogChip> chips;
  final List<CatalogShelf> shelves;
  final String? continuationToken;
}

class SearchSuggestion {
  const SearchSuggestion({required this.text, this.item});
  final String text;
  final CatalogItem? item;
}

class SearchResults {
  SearchResults({
    required this.query,
    this.filter = SearchFilter.all,
    Iterable<CatalogShelf> shelves = const [],
    this.continuationToken,
  }) : shelves = List.unmodifiable(shelves);
  final String query;
  final SearchFilter filter;
  final List<CatalogShelf> shelves;
  final String? continuationToken;
}

class ArtistDetail {
  ArtistDetail({
    required this.artist,
    this.description,
    this.artworkUrl,
    this.radioPlaylistId,
    this.shufflePlaylistId,
    this.audience,
    Iterable<Track> topTracks = const [],
    Iterable<CatalogShelf> shelves = const [],
  }) : topTracks = List.unmodifiable(topTracks),
       shelves = List.unmodifiable(shelves);
  final ArtistRef artist;
  final String? description,
      artworkUrl,
      radioPlaylistId,
      shufflePlaylistId,
      audience;
  final List<Track> topTracks;
  final List<CatalogShelf> shelves;
}

class AlbumDetail {
  AlbumDetail({
    required this.album,
    Iterable<ArtistRef> artists = const [],
    Iterable<Track> tracks = const [],
    this.year,
    this.description,
    this.playlistId,
  }) : artists = List.unmodifiable(artists),
       tracks = List.unmodifiable(tracks);
  final AlbumRef album;
  final List<ArtistRef> artists;
  final List<Track> tracks;
  final int? year;
  final String? description, playlistId;
}

class PlaylistDetail {
  PlaylistDetail({
    required this.id,
    required this.title,
    this.description,
    this.artworkUrl,
    this.continuationToken,
    Iterable<Track> tracks = const [],
  }) : tracks = List.unmodifiable(tracks);
  final String id, title;
  final String? description, artworkUrl, continuationToken;
  final List<Track> tracks;
}

class MoodCategory {
  const MoodCategory({
    required this.title,
    required this.browseId,
    this.params,
    this.colorArgb,
  });
  final String title, browseId;
  final String? params;
  final int? colorArgb;
}

class MoodSection {
  MoodSection({required this.title, required Iterable<MoodCategory> categories})
    : categories = List.unmodifiable(categories);
  final String title;
  final List<MoodCategory> categories;
}
