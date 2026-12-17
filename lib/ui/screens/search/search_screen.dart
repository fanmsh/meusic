import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/models/catalog_models.dart';
import '../../../data/models/playlist_models.dart';
import '../../../data/models/track.dart';
import '../../../providers/catalog_providers.dart';
import '../../../providers/library_providers.dart';
import '../../components/artwork_image.dart';
import '../../components/section_header.dart';
import '../../components/shimmer_placeholders.dart';
import '../../components/track_context_sheet.dart';
import '../screen_components.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});
  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _pages = Continuations<CatalogShelf>();
  late final ScrollController _scroll = ScrollController()
    ..addListener(() {
      if (!_local &&
          _submitted.isNotEmpty &&
          !_pages.failed &&
          nearEnd(_scroll)) {
        _more();
      }
    });
  Timer? _debounce;
  String _submitted = '', _suggestion = '';
  bool _local = false;
  SearchFilter _filter = SearchFilter.all;
  SearchQuery _query([String? token]) =>
      (query: _submitted, filter: _filter, continuation: token);

  void _type(String value) {
    _debounce?.cancel();
    setState(() {
      _submitted = '';
      _suggestion = '';
      _pages.reset();
    });
    final input = value.trim();
    if (input.isEmpty) return;
    if (_local) {
      setState(() => _submitted = input);
    } else {
      _debounce = Timer(
        const Duration(milliseconds: 320),
        () => setState(() => _suggestion = input),
      );
    }
  }

  void _submit(String query) {
    query = query.trim();
    if (query.isEmpty) return;
    _debounce?.cancel();
    _text.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _focus.unfocus();
    setState(() {
      _submitted = query;
      _suggestion = '';
      _pages.reset();
    });
    reportAction(
      context,
      () => ref.read(libraryActionsProvider).recordSearch(query),
    );
  }

  void _more() {
    final cursor = ref.read(searchProvider(_query())).value?.continuationToken;
    _pages.load(
      cursor,
      (token) async {
        final page = await fetchCatalog(ref, searchProvider(_query(token)));
        return (page.shelves, page.continuationToken);
      },
      () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _pages.reset();
    _text.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Widget _entity(CatalogItem item, {String? title, VoidCallback? onTap}) =>
      ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        leading: ArtworkImage(
          source: item.artworkUrl,
          size: 44,
          artist: item.kind == CatalogItemKind.artist,
        ),
        title: Text(
          title ?? item.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: item.subtitle == null
            ? null
            : Text(
                item.subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
        trailing: item.track == null
            ? const Icon(Icons.chevron_right)
            : IconButton(
                tooltip: 'More options',
                icon: const Icon(Icons.more_horiz),
                onPressed: () =>
                    showTrackContextSheet(context, ref, item.track!),
              ),
        onTap: onTap ?? () => openCatalogItem(context, ref, item),
      );

  List<Widget> _remoteResults() {
    final request = searchProvider(_query());
    return ref
        .watch(request)
        .when(
          loading: () => [const ShimmerPlaceholders.tracks()],
          error: (_, _) => [
            ScreenMessage(
              'Could not search YouTube Music.',
              retry: () => ref.invalidate(request),
            ),
          ],
          data: (result) {
            final shelves = [...result.shelves, ..._pages.items];
            final top = shelves.expand((shelf) => shelf.items).firstOrNull;
            if (top == null) return const [ScreenMessage('No matches found.')];
            bool isTop(CatalogItem item) => top.track == null
                ? item.kind == top.kind && item.id == top.id
                : item.track?.id == top.track!.id;
            return [
              const SectionHeader('Top Result'),
              Card(elevation: 2, child: _entity(top)),
              for (final shelf in shelves)
                if (shelf.items.where((item) => !isTop(item)).toList()
                    case final items when items.isNotEmpty) ...[
                  SectionHeader(
                    shelf.title.isEmpty ||
                            shelf.title.trim().toLowerCase() == 'top result'
                        ? 'More Results'
                        : shelf.title,
                  ),
                  for (final item in items) _entity(item),
                ],
              _pages.footer(result.continuationToken, _more),
            ];
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(searchHistoryProvider).value ?? [];
    return MusicPage(
      'Search',
      controller: _scroll,
      children: [
        TextField(
          controller: _text,
          focusNode: _focus,
          textInputAction: TextInputAction.search,
          onChanged: _type,
          onSubmitted: _submit,
          decoration: InputDecoration(
            hintText: 'Songs, artists, albums and more',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _text.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.cancel_outlined),
                    onPressed: () {
                      _text.clear();
                      _type('');
                      _focus.requestFocus();
                    },
                  ),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
          ),
        ),
        const SizedBox(height: 12),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('YouTube Music')),
            ButtonSegment(value: true, label: Text('My Library')),
          ],
          selected: {_local},
          showSelectedIcon: false,
          onSelectionChanged: (selected) {
            _debounce?.cancel();
            setState(() {
              _local = selected.single;
              _submitted = _text.text.trim();
              _suggestion = '';
              _pages.reset();
            });
          },
        ),
        if (_submitted.isNotEmpty) ...[
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              primary: false,
              children: [
                for (final filter in SearchFilter.values)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: ChoiceChip(
                      label: Text(
                        '${filter.name[0].toUpperCase()}${filter.name.substring(1)}',
                      ),
                      selected: filter == _filter,
                      onSelected: (_) => setState(() {
                        _filter = filter;
                        _pages.reset();
                      }),
                    ),
                  ),
              ],
            ),
          ),
          if (_local)
            _LocalSearch(_submitted, _filter)
          else
            ..._remoteResults(),
        ] else if (_text.text.trim().isEmpty) ...[
          Row(
            children: [
              const Expanded(child: SectionHeader('Recent Searches')),
              if (history.isNotEmpty)
                TextButton(
                  onPressed: () => reportAction(
                    context,
                    ref.read(libraryActionsProvider).clearSearchHistory,
                  ),
                  child: const Text('Clear All'),
                ),
            ],
          ),
          if (history.isEmpty)
            const ScreenMessage('Your recent searches will appear here.'),
          for (final row in history)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.history),
              title: Text(
                row.query,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => _submit(row.query),
              trailing: IconButton(
                tooltip: 'Remove ${row.query}',
                icon: const Icon(Icons.close),
                onPressed: () => reportAction(
                  context,
                  () =>
                      ref.read(libraryActionsProvider).removeSearch(row.query),
                ),
              ),
            ),
        ] else if (!_local) ...[
          const SectionHeader('Search Suggestions'),
          if (_suggestion.isNotEmpty)
            ...ref
                .watch(searchSuggestionsProvider(_suggestion))
                .when(
                  loading: () => <Widget>[
                    const ShimmerPlaceholders.tracks(count: 3),
                  ],
                  error: (_, _) => <Widget>[
                    const ScreenMessage(
                      'Suggestions unavailable. Press Search to continue.',
                    ),
                  ],
                  data: (suggestions) => <Widget>[
                    for (final suggestion in suggestions)
                      if (suggestion.item case final item?)
                        _entity(
                          item,
                          onTap: () {
                            _focus.unfocus();
                            reportAction(
                              context,
                              () => ref
                                  .read(libraryActionsProvider)
                                  .recordSearch(suggestion.text),
                            );
                            openCatalogItem(context, ref, item);
                          },
                        )
                      else
                        ListTile(
                          leading: const Icon(Icons.search),
                          title: Text(suggestion.text),
                          onTap: () => _submit(suggestion.text),
                        ),
                  ],
                ),
        ],
      ],
    );
  }
}

class _LocalSearch extends ConsumerWidget {
  const _LocalSearch(this.query, this.filter);
  final String query;
  final SearchFilter filter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(userPlaylistsProvider).value ?? [];
    final tracks = {
      for (final track in <Track>[
        ...?ref.watch(localTracksProvider).value,
        ...?ref.watch(libraryProvider).value?.map((record) => record.track),
        ...?ref
            .watch(downloadsProvider)
            .value
            ?.where((record) => record.status == DownloadStatus.completed)
            .map((record) => record.track),
        for (final playlist in playlists)
          ...?ref
              .watch(userPlaylistEntriesProvider(playlist.id))
              .value
              ?.map((entry) => entry.track),
      ])
        track.id: track,
    }.values;
    bool matches(String value) =>
        value.toLowerCase().contains(query.toLowerCase());
    final songs = tracks
        .where(
          (track) =>
              (filter == SearchFilter.all ||
                  (track.isVideo
                      ? filter == SearchFilter.videos
                      : filter == SearchFilter.songs)) &&
              matches(
                '${track.title} ${track.artists.map((a) => a.name).join(' ')} ${track.album?.title ?? ''}',
              ),
        )
        .toList();
    final artists = <String, List<Track>>{};
    final albums = <String, List<Track>>{};
    for (final track in tracks) {
      if (filter == SearchFilter.all || filter == SearchFilter.artists) {
        for (final artist in track.artists.where(
          (artist) => matches(artist.name),
        )) {
          (artists[artist.name] ??= []).add(track);
        }
      }
      if (track.album case final album?
          when (filter == SearchFilter.all || filter == SearchFilter.albums) &&
              matches(album.title)) {
        (albums[album.title] ??= []).add(track);
      }
    }
    final groups = [('Artists', artists), ('Albums', albums)];
    final foundPlaylists =
        filter == SearchFilter.all || filter == SearchFilter.playlists
        ? playlists.where((playlist) => matches(playlist.name)).toList()
        : <UserPlaylist>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (songs.isEmpty &&
            foundPlaylists.isEmpty &&
            groups.every((group) => group.$2.isEmpty))
          const ScreenMessage('No matches in your library.'),
        if (songs.isNotEmpty) ...[
          SectionHeader(filter == SearchFilter.videos ? 'Videos' : 'Tracks'),
          TrackRows(songs),
        ],
        for (final (label, items) in groups)
          if (items.isNotEmpty) ...[
            SectionHeader(label),
            for (final group in items.entries)
              ListTile(
                leading: ArtworkImage(
                  track: group.value.first,
                  size: 44,
                  artist: label == 'Artists',
                ),
                title: Text(group.key),
                subtitle: Text('${group.value.length} tracks in your library'),
                trailing: const Icon(Icons.play_arrow_rounded),
                onTap: () => playTracks(context, ref, group.value),
              ),
          ],
        if (foundPlaylists.isNotEmpty) const SectionHeader('Playlists'),
        for (final playlist in foundPlaylists) _LocalPlaylistResult(playlist),
      ],
    );
  }
}

class _LocalPlaylistResult extends StatelessWidget {
  const _LocalPlaylistResult(this.playlist);
  final UserPlaylist playlist;
  @override
  Widget build(BuildContext context) => ListTile(
    leading: ArtworkImage(source: playlist.artworkPath, size: 44),
    title: Text(playlist.name),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => openLocalPlaylist(context, playlist.id),
  );
}
