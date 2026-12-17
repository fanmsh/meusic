import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meusic/data/innertube/innertube_parser.dart';
import 'package:meusic/data/models/catalog_models.dart';
import 'package:meusic/data/models/playlist_models.dart';
import 'package:meusic/data/models/settings_models.dart';
import 'package:meusic/data/models/track.dart';
import 'package:meusic/providers/auth_providers.dart';
import 'package:meusic/providers/catalog_providers.dart';
import 'package:meusic/providers/core_providers.dart';
import 'package:meusic/providers/library_providers.dart';
import 'package:meusic/providers/player_providers.dart';
import 'package:meusic/providers/room_providers.dart';
import 'package:meusic/ui/components/track_context_sheet.dart';
import 'package:meusic/ui/components/track_tile.dart';
import 'package:meusic/ui/screens/explore/explore_screen.dart';
import 'package:meusic/ui/screens/home/home_screen.dart';
import 'package:meusic/ui/screens/library/playlist_detail_screen.dart';
import 'package:meusic/ui/screens/settings/settings_screen.dart';

import 'support/fake_google_auth_gateway.dart';

Track _track(String id, {TrackSource source = TrackSource.ytMusic}) =>
    Track(id: id, title: id, source: source);

CatalogShelf _shelf(String heading, Iterable<Track> tracks) => CatalogShelf(
  title: heading,
  items: [
    for (final track in tracks)
      CatalogItem(
        id: track.id,
        title: track.title,
        kind: CatalogItemKind.track,
        track: track,
      ),
  ],
);

class _Settings extends SettingsController {
  _Settings({this.speedDial = false});
  final bool speedDial;

  @override
  MeusicSettings build() =>
      MeusicSettings(reducedMotion: true, speedDialEnabled: speedDial);

  @override
  void update(MeusicSettings Function(MeusicSettings) change) =>
      state = change(state);
}

class _PlaylistActions extends LibraryActions {
  _PlaylistActions(super.ref, this.entries);
  final List<PlaylistEntry> entries;
  final added = <String>[];

  @override
  Future<void> addTrackToPlaylist(String playlistId, Track track) async {
    added.add('$playlistId/${track.id}');
    entries.add(_entry(track, entries.length));
    ref.invalidate(userPlaylistEntriesProvider(playlistId));
  }
}

PlaylistEntry _entry(Track track, int position) => PlaylistEntry(
  entryId: 'entry-$position',
  playlistId: 'list',
  track: track,
  position: position,
  addedAt: DateTime.utc(2026),
);

final _vertical = find.byWidgetPredicate(
  (widget) =>
      widget is Scrollable && widget.axisDirection == AxisDirection.down,
);

void main() {
  test('browse collects valid category chips in server order', () {
    final page = const InnerTubeParser().browse({
      'header': {
        'chipCloudRenderer': {
          'chips': [
            {
              'chipCloudChipRenderer': {
                'text': {
                  'runs': [
                    {'text': ' Energy '},
                  ],
                },
                'isSelected': true,
                'navigationEndpoint': {
                  'browseEndpoint': {'browseId': 'home', 'params': 'energy'},
                },
              },
            },
            {
              'chipCloudChipRenderer': {
                'title': {'simpleText': 'Focus'},
                'navigationEndpoint': {
                  'browseEndpoint': {'browseId': 'focus'},
                },
              },
            },
            {
              'chipCloudChipRenderer': {'text': 'No endpoint'},
            },
            {
              'chipCloudChipRenderer': {
                'text': ' ',
                'navigationEndpoint': {
                  'browseEndpoint': {'browseId': 'empty'},
                },
              },
            },
          ],
        },
      },
    });
    expect(page.chips.map((c) => (c.title, c.browseId, c.params, c.selected)), [
      ('Energy', 'home', 'energy', true),
      ('Focus', 'focus', null, false),
    ]);
    expect(() => page.chips.clear(), throwsUnsupportedError);
  });

  testWidgets(
    'Home loads chip params, clears the filter, and honors chip visibility',
    (tester) async {
      final queries = <BrowseQuery>[];
      final container = ProviderContainer.test(
        overrides: [
          settingsProvider.overrideWith(_Settings.new),
          roomStateProvider.overrideWith((ref) => const Stream.empty()),
          onRepeatTracksProvider.overrideWith((ref) async => []),
          rediscoverTracksProvider.overrideWith((ref) async => []),
          homeProvider.overrideWith(
            (ref, token) async => BrowsePage(
              chips: const [
                CatalogChip(
                  title: 'Energy',
                  browseId: 'home',
                  params: 'energy',
                ),
              ],
              shelves: [
                _shelf('Full feed', [_track('Original Track')]),
              ],
            ),
          ),
          browseProvider.overrideWith((ref, query) async {
            queries.add(query);
            return BrowsePage(
              shelves: [
                _shelf('Energy feed', [_track('Energy Track')]),
              ],
            );
          }),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await tester.pumpAndSettle();
      final chip = find.widgetWithText(FilterChip, 'Energy');
      expect(tester.widget<FilterChip>(chip).selected, isFalse);
      expect(find.text('Original Track'), findsOneWidget);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(queries, [(id: 'home', params: 'energy', continuation: null)]);
      expect(tester.widget<FilterChip>(chip).selected, isTrue);
      expect(find.text('Energy Track'), findsOneWidget);
      expect(find.text('Original Track'), findsNothing);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(tester.widget<FilterChip>(chip).selected, isFalse);
      expect(find.text('Original Track'), findsOneWidget);
      container
          .read(settingsProvider.notifier)
          .update((s) => s.copyWith(hideCategoryChips: true));
      await tester.pumpAndSettle();
      expect(chip, findsNothing);
    },
  );

  for (final heading in [
    'Mixes de canciones',
    'Миксы из треков',
    'Song\u00a0  mixes',
  ]) {
    testWidgets('Home classifies $heading as Quick Picks', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(_Settings.new),
            roomStateProvider.overrideWith((ref) => const Stream.empty()),
            onRepeatTracksProvider.overrideWith((ref) async => []),
            rediscoverTracksProvider.overrideWith((ref) async => []),
            homeProvider.overrideWith(
              (ref, token) async => BrowsePage(
                shelves: [
                  _shelf('Other shelf', [_track('Unrelated')]),
                  _shelf(heading, [_track('Localized track')]),
                ],
              ),
            ),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Quick Picks'), findsOneWidget);
      expect(find.text('Localized track'), findsOneWidget);
      expect(find.text(heading), findsNothing);
    });
  }

  for (final remote in [true, false]) {
    testWidgets(
      'Speed Dial uses ${remote ? 'the catalog shelf' : 'deduplicated history'}',
      (tester) async {
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final songs = List.generate(10, (index) => _track('Tile $index'));
        final container = ProviderContainer.test(
          overrides: [
            settingsProvider.overrideWith(_Settings.new),
            roomStateProvider.overrideWith((ref) => const Stream.empty()),
            onRepeatTracksProvider.overrideWith((ref) async => []),
            rediscoverTracksProvider.overrideWith((ref) async => []),
            listeningHistoryProvider.overrideWith(
              (ref) async => [
                for (final (index, song) in [
                  ...songs.take(1),
                  ...songs,
                ].indexed)
                  ListenEvent(
                    id: 'event-$index',
                    track: song,
                    startedAt: DateTime.utc(2026),
                    heardMs: 10000,
                  ),
              ],
            ),
            homeProvider.overrideWith(
              (ref, token) async => BrowsePage(
                shelves: [if (remote) _shelf('Listen again', songs)],
              ),
            ),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: HomeScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SpeedDialShelf), findsNothing);
        container
            .read(settingsProvider.notifier)
            .update((s) => s.copyWith(speedDialEnabled: true));
        await tester.pumpAndSettle();
        final shelf = find.byType(SpeedDialShelf);
        await tester.scrollUntilVisible(shelf, 100, scrollable: _vertical);
        Finder tile(int index) =>
            find.descendant(of: shelf, matching: find.text('Tile $index'));
        expect(tile(0), findsOneWidget);
        expect(tile(8), findsOneWidget);
        expect(tile(9), findsNothing);
        final tileBox = find
            .ancestor(of: tile(0), matching: find.byType(Material))
            .first;
        final size = tester.getSize(tileBox);
        expect(size.width, size.height);
        expect(size.width, lessThanOrEqualTo(132));
        await tester.tap(find.byTooltip('Edit Home'));
        await tester.pumpAndSettle();
        final toggle = find.widgetWithText(SwitchListTile, 'Speed Dial');
        await tester.tap(toggle);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(shelf, findsNothing);
      },
    );
  }

  final credits = Track(
    id: 'collab',
    source: TrackSource.ytMusic,
    title: 'Collaboration',
    artists: const [
      ArtistRef(name: 'Unlinked', id: ' '),
      ArtistRef(name: 'First', id: ' id-1 '),
      ArtistRef(name: ' FIRST ', id: 'duplicate'),
      ArtistRef(name: 'Second', id: 'id-2'),
      ArtistRef(name: 'Third', id: 'id-3'),
    ],
  );
  test(
    'openable artists normalize identifiers and deduplicate in byline order',
    () {
      expect(credits.openableArtists().map((a) => (a.name, a.id)), [
        ('First', 'id-1'),
        ('Second', 'id-2'),
        ('Third', 'id-3'),
      ]);
    },
  );

  testWidgets(
    'artist picker preserves byline order and collapses the player on navigation',
    (tester) async {
      final container = ProviderContainer.test();
      container.read(playerExpandedProvider.notifier).setExpanded(true);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () => openTrackArtist(context, ref, credits),
                  child: const Text('Open byline'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/artist/:id',
            builder: (_, state) =>
                Scaffold(body: Text('Artist ${state.pathParameters['id']}')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.tap(find.text('Open byline'));
      await tester.pumpAndSettle();
      expect(find.text('Unlinked'), findsNothing);
      expect(
        tester.getTopLeft(find.text('First')).dy,
        lessThan(tester.getTopLeft(find.text('Second')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Second')).dy,
        lessThan(tester.getTopLeft(find.text('Third')).dy),
      );
      expect(container.read(playerExpandedProvider), isTrue);
      await tester.tap(find.text('Second'));
      await tester.pumpAndSettle();
      expect(find.text('Artist id-2'), findsOneWidget);
      expect(container.read(playerExpandedProvider), isFalse);
    },
  );

  testWidgets(
    'playlist suggestions exclude existing and duplicate tracks and append with one tap',
    (tester) async {
      final existing = _track('Existing track');
      final local = _track('Local track', source: TrackSource.local);
      final suggestion = _track('Suggested track');
      final entries = [_entry(existing, 0), _entry(local, 1)];
      final queries = <RadioQuery>[];
      late _PlaylistActions actions;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(_Settings.new),
            currentTrackProvider.overrideWithValue(null),
            isDownloadedProvider.overrideWith((ref, id) => false),
            userPlaylistsProvider.overrideWith(
              (ref) async => [
                UserPlaylist(
                  id: 'list',
                  name: 'Test playlist',
                  createdAt: DateTime.utc(2026),
                  updatedAt: DateTime.utc(2026),
                ),
              ],
            ),
            userPlaylistEntriesProvider.overrideWith(
              (ref, id) async => entries.toList(),
            ),
            radioProvider.overrideWith((ref, query) async {
              queries.add(query);
              return BrowsePage(
                shelves: [
                  _shelf('Radio', [existing, suggestion, suggestion]),
                ],
              );
            }),
            libraryActionsProvider.overrideWith(
              (ref) => actions = _PlaylistActions(ref, entries),
            ),
          ],
          child: const MaterialApp(
            home: PlaylistDetailScreen(CollectionKind.user, id: 'list'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final add = find.byTooltip('Add Suggested track to playlist');
      await tester.scrollUntilVisible(add, 120, scrollable: _vertical);
      expect(find.text('Suggested Songs'), findsOneWidget);
      expect(queries.first, (
        id: existing.id,
        playlist: null,
        continuation: null,
      ));
      expect(find.widgetWithText(TrackTile, existing.title), findsOneWidget);
      expect(find.widgetWithText(TrackTile, suggestion.title), findsOneWidget);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(actions.added, ['list/Suggested track']);
      expect(entries.last.track, suggestion);
      expect(find.text('Added to playlist.'), findsOneWidget);
      expect(find.text('Suggested Songs'), findsNothing);
    },
  );

  testWidgets(
    'Explore refresh reloads each source and keeps a stable order between refreshes',
    (tester) async {
      final calls = [0, 0, 0];
      final original = List.generate(
        10,
        (index) => MoodCategory(title: 'Mood $index', browseId: '$index'),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(_Settings.new),
            newReleasesProvider.overrideWith((ref, token) async {
              calls[0]++;
              return BrowsePage();
            }),
            chartsProvider.overrideWith((ref, token) async {
              calls[1]++;
              return BrowsePage();
            }),
            moodsProvider.overrideWith((ref) async {
              calls[2]++;
              return [
                MoodSection(title: 'Moods & Genres', categories: original),
              ];
            }),
          ],
          child: const MaterialApp(home: ExploreScreen()),
        ),
      );
      await tester.pumpAndSettle();
      List<String?> order() => tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data)
          .where((text) => text?.startsWith('Mood ') == true)
          .toList();
      final first = order();
      expect(first, hasLength(10));
      await tester.pump();
      expect(order(), first);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 450));
      await tester.pumpAndSettle();
      expect(calls, [2, 2, 2]);
      expect(order(), isNot(first));
      expect(
        original.map((mood) => mood.title),
        List.generate(10, (i) => 'Mood $i'),
      );
    },
  );

  testWidgets('Settings renders Stage 11 toggles and backup controls', (
    tester,
  ) async {
    final container = ProviderContainer.test(
      overrides: [
        settingsProvider.overrideWith(_Settings.new),
        googleAuthGatewayProvider.overrideWithValue(FakeGoogleAuthGateway()),
        downloadStorageProvider.overrideWith((ref) async => 0),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in [
      'Hide Player Handle',
      'Lyrics Preview in Player',
      'Playback Haptics',
      'Keep Screen On in Player',
      'Speed Dial on Home',
      'Hide Category Chips',
    ]) {
      final toggle = find.widgetWithText(SwitchListTile, label);
      await tester.scrollUntilVisible(toggle, 200, scrollable: _vertical);
      expect(toggle, findsOneWidget);
    }
    for (final label in [
      'Data & Backup',
      'Automatic Backups',
      'Back Up Now',
      'Share Latest Backup',
      'Restore Backup',
    ]) {
      final row = find.text(label);
      await tester.scrollUntilVisible(row, 150, scrollable: _vertical);
      expect(row, findsOneWidget);
    }
    final frequency = find.text('Automatic Backups');
    await Scrollable.ensureVisible(tester.element(frequency), alignment: .4);
    await tester.pumpAndSettle();
    await tester.tap(frequency);
    await tester.pumpAndSettle();
    final options = find.byType(SimpleDialog);
    for (final label in ['Off', 'Daily', 'Weekly']) {
      expect(
        find.descendant(of: options, matching: find.text(label)),
        findsOneWidget,
      );
    }
    await tester.tap(find.text('Weekly'));
    await tester.pumpAndSettle();
    expect(
      container.read(settingsProvider).autoBackupInterval,
      BackupInterval.weekly,
    );
  });
}
