import '../auth/google_auth_service.dart';
import '../models/catalog_models.dart';
import '../models/track.dart';
import 'json_read.dart';

class InnerTubeParser {
  const InnerTubeParser();

  static const _rows = {
    'musicResponsiveListItemRenderer',
    'musicTwoRowItemRenderer',
    'playlistPanelVideoRenderer',
    'musicMultiRowListItemRenderer',
  };
  static const _shelves = {
    'musicCarouselShelfRenderer',
    'musicShelfRenderer',
    'musicShelfContinuation',
    'musicPlaylistShelfRenderer',
    'musicPlaylistShelfContinuation',
    'gridRenderer',
    'gridContinuation',
    'musicCardShelfRenderer',
    'appendContinuationItemsAction',
  };
  static const _headers = [
    'musicResponsiveHeaderRenderer',
    'musicImmersiveHeaderRenderer',
    'musicVisualHeaderRenderer',
    'musicDetailHeaderRenderer',
    'musicEditablePlaylistDetailHeaderRenderer',
    'musicHeaderRenderer',
  ];

  Iterable<({String key, JsonMap value})> _renderers(
    Object? node,
    Set<String> keys,
  ) sync* {
    if (node is Map) {
      for (final e in object(node).entries) {
        if (keys.contains(e.key)) {
          yield (key: e.key, value: object(e.value));
        } else if (e.key != 'reloadContinuationItemsCommand') {
          yield* _renderers(e.value, keys);
        }
      }
    } else if (node is List) {
      for (final e in array(node)) {
        yield* _renderers(e, keys);
      }
    }
  }

  JsonMap _header(JsonMap json) {
    for (final key in _headers) {
      final header = object(field(json, key));
      if (header.isNotEmpty) return header;
    }
    return const {};
  }

  String? _art(Object? node) {
    final thumbs = array(field(node, 'thumbnails'));
    return thumbs.reversed
        .map((t) => string(object(t)['url']))
        .whereType<String>()
        .firstOrNull;
  }

  String? _firstText(JsonMap node, List<String> keys) =>
      keys.map((k) => textOf(node[k])).whereType<String>().firstOrNull;

  Object? _cell(Object? raw) =>
      object(field(raw, 'musicResponsiveListItemFlexColumnRenderer'))['text'];

  String? _browseId(Object? node) =>
      string(object(field(node, 'browseEndpoint'))['browseId']);

  List<ArtistRef> _artists(Object? source, {bool unlinked = false}) {
    final result = <ArtistRef>[];
    for (final raw in array(object(source)['runs'])) {
      final run = object(raw);
      final name = string(run['text'])?.trim();
      final id = _browseId(run);
      if (name == null || name.isEmpty) continue;
      if (id?.startsWith('UC') == true ||
          id?.startsWith('MPLA') == true ||
          (unlinked &&
              id == null &&
              RegExp(r'[\p{L}]', unicode: true).hasMatch(name) &&
              !RegExp(
                r'views?|subscribers?|listeners?|^(song|video|album|single|ep|artist|playlist)$',
                caseSensitive: false,
              ).hasMatch(name))) {
        result.add(ArtistRef(name: name, id: id));
      }
    }
    return result;
  }

  int? _duration(Object? value) {
    final text = textOf(value)?.trim();
    if (text == null || !RegExp(r'^\d+(?::\d{2}){1,2}$').hasMatch(text)) {
      return null;
    }
    var seconds = 0;
    for (final part in text.split(':')) {
      final n = int.tryParse(part);
      if (n == null || n > 1000000) return null;
      seconds = seconds * 60 + n;
    }
    return seconds * 1000;
  }

  CatalogItem? _item(
    JsonMap row, {
    bool card = false,
    bool counterpart = false,
  }) {
    final cells = array(row['flexColumns']).map(_cell).toList();
    final titleNode = row['title'] ?? row['headline'] ?? cells.firstOrNull;
    final title = textOf(titleNode);
    if (title == null) return null;

    final primaryNav =
        row['navigationEndpoint'] ?? field(titleNode, 'navigationEndpoint');
    final nav = object(primaryNav);
    final browse = object(nav['browseEndpoint']);
    final browseId = string(browse['browseId']);
    final pageType = string(field(browse, 'pageType')) ?? '';
    final video = object(
      nav['watchEndpoint'] ??
          (browseId == null
              ? field(row['onTap'] ?? row['overlay'], 'watchEndpoint')
              : null) ??
          (card && browseId == null ? field(row, 'watchEndpoint') : null),
    );
    var videoId =
        string(row['videoId']) ??
        string(object(row['playlistItemData'])['videoId']) ??
        string(video['videoId']);
    var videoType =
        string(field(video, 'musicVideoType')) ??
        string(field(row['menu'], 'musicVideoType'));
    if (counterpart) {
      for (final raw in array(row['counterpart'])) {
        final watch = object(field(raw, 'watchEndpoint'));
        final id = string(watch['videoId']);
        if (field(watch, 'musicVideoType') == 'MUSIC_VIDEO_TYPE_ATV' &&
            id != null) {
          videoId = id;
          videoType = 'MUSIC_VIDEO_TYPE_ATV';
          break;
        }
      }
    }
    final subtitles = [
      row['subtitle'],
      row['longBylineText'],
      row['shortBylineText'],
      ...cells.skip(1),
    ];
    final label = subtitles.map(textOf).whereType<String>().firstOrNull;
    final art = _art(row['thumbnail'] ?? row['thumbnailRenderer'] ?? row);
    if (videoId != null) {
      var artists = <ArtistRef>{for (final sub in subtitles) ..._artists(sub)}
          .toList();
      if (artists.isEmpty) {
        for (final sub in subtitles) {
          artists = _artists(sub, unlinked: true);
          if (artists.isNotEmpty) break;
        }
      }
      AlbumRef? album;
      for (final sub in subtitles) {
        for (final r in array(object(sub)['runs'])) {
          final id = _browseId(r);
          final name = textOf(object(r)['text']);
          if (name != null && id?.startsWith('MPRE') == true) {
            album = AlbumRef(id: id, title: name);
          }
        }
      }
      final duration = [
        row['lengthText'],
        ...array(row['fixedColumns']).map((e) => field(e, 'text')),
        for (final sub in subtitles)
          ...array(object(sub)['runs']).map((r) => object(r)['text']),
      ].map(_duration).whereType<int>().firstOrNull;
      final isVideo =
          const {
            'MUSIC_VIDEO_TYPE_OMV',
            'MUSIC_VIDEO_TYPE_UGC',
          }.contains(videoType) ||
          (videoType == null && label?.startsWith('Video') == true);
      return CatalogItem(
        id: videoId,
        kind: isVideo ? CatalogItemKind.video : CatalogItemKind.track,
        title: title,
        subtitle: label,
        artworkUrl: art,
        track: Track(
          id: videoId,
          source: TrackSource.ytMusic,
          title: title,
          artists: artists,
          album: album,
          durationMs: duration,
          artworkUrl: art,
          isVideo: isVideo,
          isExplicit: fields(
            row['badges'],
            'iconType',
          ).contains('MUSIC_EXPLICIT_BADGE'),
        ),
      );
    }

    final playlistId =
        string(object(nav['watchPlaylistEndpoint'])['playlistId']) ??
        string(field(row['overlay'], 'playlistId'));
    final id = browseId ?? playlistId;
    if (id == null) return null;
    final kind = switch (pageType) {
      'MUSIC_PAGE_TYPE_ARTIST' ||
      'MUSIC_PAGE_TYPE_USER_CHANNEL' => CatalogItemKind.artist,
      'MUSIC_PAGE_TYPE_ALBUM' ||
      'MUSIC_PAGE_TYPE_AUDIOBOOK' => CatalogItemKind.album,
      'MUSIC_PAGE_TYPE_PLAYLIST' => CatalogItemKind.playlist,
      _ when id.startsWith('UC') || id.startsWith('MPLA') =>
        CatalogItemKind.artist,
      _ when id.startsWith('MPRE') => CatalogItemKind.album,
      _ when id.startsWith('FEmusic_moods') => CatalogItemKind.mood,
      _ => CatalogItemKind.playlist,
    };
    return CatalogItem(
      id: id,
      kind: kind,
      title: title,
      subtitle: label,
      artworkUrl: art,
      browseId: browseId,
      playlistId: playlistId,
      params: string(browse['params']),
    );
  }

  List<CatalogItem> _items(Object? node, {bool counterpart = false}) =>
      _renderers(node, _rows)
          .map((r) => _item(r.value, counterpart: counterpart))
          .whereType<CatalogItem>()
          .toList();

  List<CatalogShelf> _sections(JsonMap json) {
    final shelves = <CatalogShelf>[];
    for (final node in _renderers(json, _shelves)) {
      final shelf = node.value;
      final header = shelf['header'];
      final heading =
          textOf(field(header, 'title')) ?? _firstText(shelf, ['title']);
      final card = node.key == 'musicCardShelfRenderer';
      final primary = card ? _item(shelf, card: true) : null;
      final contents =
          shelf['contents'] ?? shelf['items'] ?? shelf['continuationItems'];
      final items = [?primary, ..._items(contents)];
      final endpoint = object(
        field(header ?? shelf['bottomEndpoint'], 'browseEndpoint'),
      );
      if (items.isNotEmpty) {
        shelves.add(
          CatalogShelf(
            title: card
                ? textOf(field(header, 'title')) ?? 'Top Result'
                : heading ?? '',
            subtitle: textOf(field(header, 'subtitle')),
            items: items,
            browseId: string(endpoint['browseId']),
            params: string(endpoint['params']),
          ),
        );
      }
    }
    if (shelves.isEmpty) {
      final rows = _items(json);
      if (rows.isNotEmpty) shelves.add(CatalogShelf(title: '', items: rows));
    }
    return shelves;
  }

  String? _token(Object? scope) {
    for (final renderer in fields(scope, 'continuationItemRenderer')) {
      final token = string(field(renderer, 'token'));
      if (token != null) return token;
    }
    for (final key in ['nextContinuationData', 'nextRadioContinuationData']) {
      final token = string(field(field(scope, key), 'continuation'));
      if (token != null) return token;
    }
    return null;
  }

  BrowsePage browse(JsonMap json) => BrowsePage(
    shelves: _sections(json),
    chips: _chips(json),
    continuationToken: _token(json),
  );

  Iterable<CatalogChip> _chips(JsonMap json) sync* {
    for (final cloud in _renderers(json, const {'chipCloudRenderer'})) {
      for (final chip in _renderers(cloud.value, const {
        'chipCloudChipRenderer',
      })) {
        final row = chip.value;
        final title = _firstText(row, ['text', 'title'])?.trim();
        final endpoint = object(
          object(row['navigationEndpoint'])['browseEndpoint'],
        );
        final id = string(endpoint['browseId'])?.trim();
        if (title == null || title.isEmpty || id == null || id.isEmpty) {
          continue;
        }
        yield CatalogChip(
          title: title,
          browseId: id,
          params: string(endpoint['params']),
          selected: row['isSelected'] == true,
        );
      }
    }
  }

  BrowsePage home(JsonMap json) => browse(json);

  BrowsePage libraryPlaylists(JsonMap json) {
    final sections = _renderers(json, const {
      'gridRenderer',
      'gridContinuation',
      'musicShelfRenderer',
      'musicShelfContinuation',
      'appendContinuationItemsAction',
    }).map((section) => section.value).toList();
    final playlists = <String, CatalogItem>{};
    for (final row in _renderers(sections, _rows)) {
      final item = _item(row.value);
      if (item == null ||
          item.kind != CatalogItemKind.playlist ||
          item.title.trim().toLowerCase() == 'new playlist') {
        continue;
      }
      final id = (item.browseId ?? item.playlistId)?.trim() ?? '';
      final normalized = id.startsWith('VL') ? id.substring(2) : id;
      if (normalized.isEmpty ||
          normalized.contains('PLAYLIST_CREATION') ||
          normalized.startsWith('FE')) {
        continue;
      }
      final endpoint =
          row.value['navigationEndpoint'] ??
          field(row.value['title'], 'navigationEndpoint');
      if (field(endpoint, 'createPlaylistEndpoint') != null ||
          field(endpoint, 'createPlaylistDialogRenderer') != null ||
          field(endpoint, 'iconType') == 'PLAYLIST_CREATION') {
        continue;
      }
      playlists.putIfAbsent(normalized, () => item);
    }
    return BrowsePage(
      shelves: [
        if (playlists.isNotEmpty)
          CatalogShelf(
            title: 'YouTube Music Playlists',
            items: playlists.values,
          ),
      ],
      continuationToken: _token(sections) ?? _token(json),
    );
  }

  List<MoodSection> moods(JsonMap json) {
    final output = <MoodSection>[];
    for (final section in _renderers(json, _shelves)) {
      final shelf = section.value;
      final categories = <MoodCategory>[];
      for (final raw in fields(shelf, 'musicNavigationButtonRenderer')) {
        final row = object(raw);
        final title = textOf(row['buttonText']);
        final endpoint = object(field(row, 'browseEndpoint'));
        final id = string(endpoint['browseId']);
        if (title != null && id != null) {
          categories.add(
            MoodCategory(
              title: title,
              browseId: id,
              params: string(endpoint['params']),
              colorArgb: number(field(row, 'leftStripeColor'))?.toInt(),
            ),
          );
        }
      }
      if (categories.isNotEmpty) {
        output.add(
          MoodSection(
            title:
                textOf(shelf['title']) ??
                textOf(field(shelf['header'], 'title')) ??
                '',
            categories: categories,
          ),
        );
      }
    }
    return output;
  }

  SearchResults search(JsonMap json, String query, SearchFilter filter) =>
      SearchResults(
        query: query,
        filter: filter,
        shelves: _sections(json),
        continuationToken: _token(json),
      );

  List<SearchSuggestion> suggestions(JsonMap json) {
    final rows = _renderers(json, {..._rows, 'searchSuggestionRenderer'});
    return [
      for (final row in rows)
        if (row.key == 'searchSuggestionRenderer') ...[
          if (_firstText(row.value, ['suggestion', 'title'])
              case final String query)
            SearchSuggestion(text: query),
        ] else if (_item(row.value) case final CatalogItem item)
          SearchSuggestion(text: item.title, item: item),
    ];
  }

  ArtistDetail artist(JsonMap json, String id) {
    final header = _header(json);
    final shelves = _sections(json);
    String? playlist(Object? command, String prefix) =>
        fields(
          command,
          'playlistId',
        ).whereType<String>().where((p) => p.startsWith(prefix)).firstOrNull ??
        fields(command, 'playlistId').whereType<String>().firstOrNull;
    return ArtistDetail(
      artist: ArtistRef(name: textOf(header['title']) ?? id, id: id),
      description: textOf(header['description']),
      audience: _firstText(header, [
        'monthlyListenerCount',
        'subscriberCountText',
        'subtitle',
      ]),
      artworkUrl: _art(header),
      radioPlaylistId: playlist(header['startRadioButton'], 'RD'),
      shufflePlaylistId: playlist(
        header['playButton'] ?? header['shuffleButton'],
        'RDA',
      ),
      topTracks: shelves
          .expand((s) => s.items)
          .map((i) => i.track)
          .whereType<Track>()
          .where((t) => !t.isVideo),
      shelves: shelves,
    );
  }

  AlbumDetail album(JsonMap json, String id) {
    final header = _header(json);
    final art = _art(header);
    var artists = _artists(header['straplineTextOne']);
    if (artists.isEmpty) artists = _artists(header['subtitle'], unlinked: true);
    final album = AlbumRef(
      id: id,
      title: textOf(header['title']) ?? id,
      artworkUrl: art,
    );
    final tracks = _sections(json)
        .expand((s) => s.items)
        .map((i) => i.track)
        .whereType<Track>();
    final year = RegExp(r'\b(?:19|20)\d{2}\b')
        .firstMatch(textOf(header['subtitle']) ?? '')
        ?.group(0);
    return AlbumDetail(
      album: album,
      artists: artists,
      year: int.tryParse(year ?? ''),
      description:
          textOf(header['description']) ?? textOf(field(header, 'description')),
      playlistId: string(field(header['buttons'] ?? header, 'playlistId')),
      tracks: tracks.map(
        (t) => t.copyWith(
          album: t.album ?? album,
          artists: t.artists.isEmpty ? artists : t.artists,
          artworkUrl: t.artworkUrl ?? art,
        ),
      ),
    );
  }

  PlaylistDetail playlist(JsonMap json, String id) {
    final editable = object(
      field(json, 'musicEditablePlaylistDetailHeaderRenderer'),
    );
    final wrapped = object(editable['header']);
    final nested = object(
      wrapped['musicResponsiveHeaderRenderer'] ??
          wrapped['musicDetailHeaderRenderer'],
    );
    final header = textOf(editable['title']) != null
        ? editable
        : nested.isNotEmpty
        ? nested
        : _header(json);
    var sections = _renderers(json, const {
      'musicPlaylistShelfRenderer',
      'musicPlaylistShelfContinuation',
      'appendContinuationItemsAction',
    }).map((s) => s.value).toList();
    List<Track> readTracks(Iterable<JsonMap> source) =>
        source.expand(_items).map((r) => r.track).whereType<Track>().toList();
    var tracks = readTracks(sections);
    if (tracks.isEmpty) {
      final fallback =
          _renderers(json, const {
                'musicShelfRenderer',
                'musicShelfContinuation',
              })
              .map((s) => s.value)
              .where(
                (shelf) =>
                    field(shelf['continuations'], 'reloadContinuationData') ==
                    null,
              )
              .toList();
      final fallbackTracks = readTracks(fallback);
      if (sections.isEmpty || fallbackTracks.isNotEmpty) {
        sections = fallback;
        tracks = fallbackTracks;
      }
    }
    return PlaylistDetail(
      id: id,
      title: textOf(header['title']) ?? id,
      artworkUrl: _art(header),
      description: textOf(header['description']),
      tracks: tracks,
      continuationToken: _token(sections),
    );
  }

  GoogleAccountProfile? accountProfile(
    JsonMap json, {
    String? fallbackId,
    bool isBrandAccount = false,
  }) {
    final header = _renderers(json, const {'activeAccountHeaderRenderer'})
        .firstOrNull
        ?.value;
    if (header == null) return null;
    final name = textOf(header['accountName'])?.trim();
    if (name == null || name.isEmpty) return null;
    final email =
        textOf(header['email'])?.trim() ??
        textOf(header['channelHandle'])?.trim() ??
        '';
    final resolvedId = (fallbackId != null && fallbackId.trim().isNotEmpty)
        ? fallbackId.trim()
        : (email.isNotEmpty ? email : name);
    return GoogleAccountProfile(
      id: resolvedId,
      email: email,
      displayName: name,
      photoUrl: _art(header['accountPhoto']),
      isBrandAccount: isBrandAccount,
    );
  }

  BrowsePage radio(JsonMap json) {
    final panels = fields(json, 'playlistPanelRenderer').toList();
    final items = _items(panels.isEmpty ? json : panels, counterpart: true);
    return BrowsePage(
      shelves: [
        if (items.isNotEmpty) CatalogShelf(title: 'Up Next', items: items),
      ],
      continuationToken: _token(panels.isEmpty ? json : panels),
    );
  }
}
