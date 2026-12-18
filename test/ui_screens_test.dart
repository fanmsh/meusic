import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meusic/app.dart';
import 'package:meusic/core/theme/artwork_palette.dart';
import 'package:meusic/core/utils/result.dart';
import 'package:meusic/data/auth/google_auth_service.dart';
import 'package:meusic/data/db/meusic_database.dart';
import 'package:meusic/data/lyrics/lyrics_repository.dart';
import 'package:meusic/data/models/catalog_models.dart';
import 'package:meusic/data/models/lyrics_models.dart';
import 'package:meusic/data/models/playlist_models.dart';
import 'package:meusic/data/models/queue_models.dart';
import 'package:meusic/data/models/room_models.dart';
import 'package:meusic/data/models/settings_models.dart';
import 'package:meusic/data/models/track.dart';
import 'package:meusic/data/room/me_and_u_service.dart';
import 'package:meusic/providers/auth_providers.dart';
import 'package:meusic/providers/catalog_providers.dart';
import 'package:meusic/providers/core_providers.dart';
import 'package:meusic/providers/library_providers.dart';
import 'package:meusic/providers/lyrics_providers.dart';
import 'package:meusic/providers/player_providers.dart';
import 'package:meusic/providers/room_providers.dart';
import 'package:meusic/ui/player/dynamic_mesh_background.dart';
import 'package:meusic/ui/player/lyrics_view.dart';
import 'package:meusic/ui/screens/home/home_screen.dart';
import 'package:meusic/ui/screens/library/playlist_detail_screen.dart';
import 'package:meusic/ui/screens/screen_components.dart';
import 'package:meusic/ui/screens/search/search_screen.dart';
import 'package:meusic/ui/shell/app_router.dart';
import 'package:meusic/ui/shell/floating_nav_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_google_auth_gateway.dart';

final _track = Track(
  id: '12345678901',
  source: TrackSource.ytMusic,
  title: 'Catalog fixture',
);

class _QuietSettings extends SettingsController {
  _QuietSettings({this.reducedMotion = true});
  final bool reducedMotion;
  @override
  MeusicSettings build() => MeusicSettings(reducedMotion: reducedMotion);
  @override
  void update(MeusicSettings Function(MeusicSettings) change) =>
      state = change(state);
}

class _EmptyFavorites extends LibraryController {
  @override
  Future<List<FavoriteRecord>> build() async => const [];
}

class _FixtureLyrics extends LyricsController {
  _FixtureLyrics(this.selection);
  final Future<LyricsSelection> selection;
  @override
  Future<LyricsSelection> build() => selection;
}

class _NoSearchHistoryWrites extends LibraryActions {
  _NoSearchHistoryWrites(super.ref);
  @override
  Future<void> recordSearch(String query) async {}
}

class _Room extends MeAndUService {
  _Room() : super(relayUrl: Uri.parse('wss://relay.example/ws'));
  final _states = StreamController<MeAndURoomState>.broadcast();
  final _pending = StreamController<List<RoomParticipant>>.broadcast();
  MeAndURoomState snapshot = MeAndURoomState(roomId: '', hostId: '');
  String? decision;
  @override
  MeAndURoomState get state => snapshot;
  @override
  bool get isHost => snapshot.hostId == 'host';
  @override
  Stream<MeAndURoomState> get states => _states.stream;
  @override
  Stream<List<RoomParticipant>> get pendingJoins => _pending.stream;
  @override
  Future<void> create(String username) async {
    snapshot = MeAndURoomState(
      roomId: 'CODE123',
      hostId: 'host',
      syncStatus: RoomSyncStatus.synced,
      participants: [RoomParticipant(id: 'host', displayName: username)],
    );
    _states.add(snapshot);
    _pending.add(const [
      RoomParticipant(id: 'guest', displayName: 'Guest request'),
    ]);
  }

  @override
  void decideJoin(String id, {required bool approve}) {
    decision = '$id/$approve';
    _pending.add(const []);
  }

  @override
  Future<void> leave() async {
    snapshot = MeAndURoomState(roomId: '', hostId: '');
    if (!_states.isClosed) _states.add(snapshot);
  }

  @override
  Future<void> dispose() async {
    await super.dispose();
    await _states.close();
    await _pending.close();
  }
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
}

class _FakeAuthDio implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode({
        'actions': [
          {
            'openPopupAction': {
              'popup': {
                'multiPageMenuRenderer': {
                  'header': {
                    'activeAccountHeaderRenderer': {
                      'accountName': {
                        'runs': [
                          {'text': googleProfile.displayName},
                        ],
                      },
                      'email': {
                        'runs': [
                          {'text': googleProfile.email},
                        ],
                      },
                    },
                  },
                },
              },
            },
          },
        ],
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  Future<ProviderContainer> accountScreen(
    WidgetTester tester,
    String path,
    FakeGoogleAuthGateway gateway, {
    String? failDetail,
  }) async {
    _phone(tester);
    final dio = Dio()..httpClientAdapter = _FakeAuthDio();
    addTearDown(() => dio.close(force: true));
    final container = ProviderContainer.test(
      overrides: [
        settingsProvider.overrideWith(_QuietSettings.new),
        httpProvider.overrideWithValue(dio),
        googleAuthGatewayProvider.overrideWithValue(gateway),
        youtubeAccountPlaylistsProvider.overrideWith((ref, token) async {
          if (!ref.watch(googleAuthProvider).isSignedIn) return BrowsePage();
          return BrowsePage(
            shelves: [
              CatalogShelf(
                title: 'YouTube Music Playlists',
                items: [
                  if (token == null)
                    const CatalogItem(
                      id: 'VLPL_fixture',
                      browseId: 'VLPL_fixture',
                      playlistId: 'PL_fixture',
                      kind: CatalogItemKind.playlist,
                      title: 'YouTube Test Mix',
                      subtitle: '1 tracks',
                    )
                  else
                    const CatalogItem(
                      id: 'VLPL_more',
                      browseId: 'VLPL_more',
                      playlistId: 'PL_more',
                      kind: CatalogItemKind.playlist,
                      title: 'Second Page Mix',
                      subtitle: '2 tracks',
                    ),
                ],
              ),
            ],
            continuationToken: token == null ? 'more' : null,
          );
        }),
        if (failDetail != null)
          youtubeAccountPlaylistProvider.overrideWith((ref, query) async {
            if (ref.watch(googleAuthProvider).isSignedIn) {
              throw AuthRequiredFailure(failDetail);
            }
            throw const AuthRequiredFailure();
          })
        else if (path != '/playlist/youtube/VLLM')
          youtubeAccountPlaylistProvider.overrideWith(
            (ref, query) async =>
                PlaylistDetail(id: query.id, title: 'Private Playlist Detail'),
          ),
        playlistProvider.overrideWith(
          (ref, query) async =>
              PlaylistDetail(id: query.id, title: 'Public Playlist Detail'),
        ),
        roomStateProvider.overrideWith((ref) => const Stream.empty()),
        queueStateProvider.overrideWith((ref) => Stream.value(QueueState())),
        playbackErrorsProvider.overrideWith((ref) => const Stream.empty()),
        libraryProvider.overrideWith(_EmptyFavorites.new),
        userPlaylistsProvider.overrideWith((ref) async => const []),
        downloadsProvider.overrideWith((ref) async => const []),
        localTracksProvider.overrideWith((ref) async => const []),
        listeningHistoryProvider.overrideWith((ref) async => const []),
        listeningStatsProvider.overrideWith(
          (ref) async => ListeningStatsSummary(listenCount: 0, heardMs: 0),
        ),
        downloadStorageProvider.overrideWith((ref) async => 0),
      ],
    );
    final router = container.read(appRouterProvider)..go(path);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('signed-out Library opens a playlist link without YouTube auth', (
    tester,
  ) async {
    final gateway = FakeGoogleAuthGateway();
    await accountScreen(tester, '/library', gateway);
    expect(find.text('Sign in to YouTube Music'), findsOneWidget);
    expect(find.text('Open by Link'), findsOneWidget);
    expect(find.text('YouTube Music Playlists'), findsNothing);
    await tester.tap(find.text('Open by Link'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'https://example.com/?list=PL_fixture',
    );
    await tester.tap(find.text('Open Playlist'));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter a valid YouTube playlist URL or ID.'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byType(TextField),
      'https://music.youtube.com/playlist?list=PL_fixture',
    );
    await tester.tap(find.text('Open Playlist'));
    await tester.pumpAndSettle();
    final detail = tester.widget<PlaylistDetailScreen>(
      find.byType(PlaylistDetailScreen),
    );
    expect(detail.kind, CollectionKind.remote);
    expect(detail.id, 'PL_fixture');
    expect(gateway.loginRequests, isEmpty);
  });

  testWidgets(
    'Library signs in directly with one tap via YouTube Music WebView',
    (tester) async {
      final gateway = FakeGoogleAuthGateway();
      await accountScreen(tester, '/library', gateway);
      await tester.tap(find.text('Sign In'));
      await tester.pumpAndSettle();
      expect(gateway.loginRequests.single.mode, WebSessionMode.signIn);
      expect(find.text(googleProfile.displayName!), findsOneWidget);
      expect(find.text('Switch Channel'), findsOneWidget);
    },
  );

  testWidgets(
    'signed-in Library paginates, refreshes and opens an account playlist',
    (tester) async {
      final gateway = FakeGoogleAuthGateway(stored: youtubeStoredSession);
      await accountScreen(tester, '/library', gateway);
      expect(find.text(googleProfile.displayName!), findsOneWidget);
      expect(find.text(googleProfile.email), findsOneWidget);
      expect(find.text('Liked Music'), findsOneWidget);
      expect(find.text('YouTube Test Mix'), findsOneWidget);
      expect(find.text('1 tracks'), findsOneWidget);
      await tester.tap(find.text('Load More'));
      await tester.pumpAndSettle();
      expect(find.text('Second Page Mix'), findsOneWidget);
      await tester.tap(find.byTooltip('Refresh YouTube playlists'));
      await tester.pumpAndSettle();
      expect(find.text('Second Page Mix'), findsNothing);
      expect(find.text('Load More'), findsOneWidget);
      await tester.tap(find.text('YouTube Test Mix'));
      await tester.pumpAndSettle();
      final detail = tester.widget<PlaylistDetailScreen>(
        find.byType(PlaylistDetailScreen),
      );
      expect(detail.key, const ValueKey('yt-PL_fixture'));
      expect(detail.kind, CollectionKind.youtubeAccount);
      expect(detail.id, 'PL_fixture');
      expect(find.text('Private Playlist Detail'), findsOneWidget);
    },
  );

  testWidgets(
    'Settings offers one-tap YouTube sign-in, Switch Channel and confirmed sign-out',
    (tester) async {
      final gateway = FakeGoogleAuthGateway();
      await accountScreen(tester, '/settings', gateway);
      expect(find.text('Account'), findsOneWidget);
      expect(find.text('Sign in to YouTube Music'), findsOneWidget);
      expect(find.text('Google Web Client ID'), findsNothing);

      await tester.tap(find.text('Sign in to YouTube Music'));
      await tester.pumpAndSettle();
      expect(find.text(googleProfile.displayName!), findsOneWidget);
      expect(find.text(googleProfile.email), findsOneWidget);
      expect(find.text('Switch Channel'), findsOneWidget);
      expect(find.text('Refresh YouTube Library'), findsOneWidget);

      await tester.tap(find.text('Switch Channel'));
      await tester.pumpAndSettle();
      expect(gateway.loginRequests.last.mode, WebSessionMode.switchChannel);
      expect(gateway.loginRequests.last.initialCookie, youtubeCookie);
      expect(find.textContaining('Brand channel'), findsOneWidget);

      await tester.tap(find.text('Sign Out'));
      await tester.pumpAndSettle();
      expect(find.text('Sign out of YouTube Music?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Sign Out'));
      await tester.pumpAndSettle();
      expect(find.text('Sign in to YouTube Music'), findsOneWidget);
      expect(gateway.clearCalls, 1);
    },
  );

  testWidgets(
    'an account playlist deep link offers sign-in and retry while signed out',
    (tester) async {
      await accountScreen(
        tester,
        '/playlist/youtube/VLLM',
        FakeGoogleAuthGateway(),
      );
      expect(find.text('Liked Music'), findsOneWidget);
      expect(find.text('Sign in to YouTube Music'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    },
  );

  testWidgets('account playlist 401 offers re-sign-in and retry', (
    tester,
  ) async {
    const message = 'Your YouTube Music session expired. Please sign in again.';
    await accountScreen(
      tester,
      '/playlist/youtube/VLLM',
      FakeGoogleAuthGateway(stored: youtubeStoredSession),
      failDetail: message,
    );
    expect(find.text(message), findsOneWidget);
    expect(find.text('Sign in to YouTube Music'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  for (final hero in [false, true]) {
    testWidgets(
      'MusicPage morphs one unclipped ${hero ? 'hero' : 'plain'} title',
      (tester) async {
        _phone(tester);
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        const title = 'A long title that needs room to collapse elegantly';
        final extent = hero ? 286.0 : 112.0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [settingsProvider.overrideWith(_QuietSettings.new)],
            child: MaterialApp(
              home: MediaQuery(
                data: const MediaQueryData(
                  padding: EdgeInsets.fromLTRB(8, 24, 12, 0),
                ),
                child: MusicPage(
                  title,
                  controller: scroll,
                  headerHeight: extent,
                  header: hero ? const ColoredBox(color: Colors.indigo) : null,
                  actions: [
                    IconButton(
                      onPressed: () {},
                      icon: const Icon(Icons.more_vert),
                    ),
                  ],
                  children: const [SizedBox(height: 1000)],
                ),
              ),
            ),
          ),
        );
        final text = find.text(title, skipOffstage: false);
        final action = find.byIcon(Icons.more_vert);
        final sizes = <double>[];
        final offsets = <double>[];
        for (final t in [0.0, .25, .50, .75, 1.0]) {
          scroll.jumpTo((extent - 56) * t);
          await tester.pump();
          expect(text, findsOneWidget);
          expect(
            tester.widget<SliverAppBar>(find.byType(SliverAppBar)).title,
            isNull,
          );
          final widget = tester.widget<Text>(text);
          sizes.add(widget.style!.fontSize!);
          final rect = tester.getRect(text);
          offsets.add(rect.center.dy);
          final headerRect = tester.getRect(find.byType(AppBar));
          expect(headerRect.contains(rect.topLeft), isTrue);
          expect(rect.bottom, lessThanOrEqualTo(headerRect.bottom));
          if (t == 0) {
            expect(rect.top, greaterThan(tester.getRect(action).bottom));
          }
          if (t == 1) {
            expect(rect.right, lessThan(tester.getRect(action).left));
            expect(rect.center.dy, closeTo(tester.getCenter(action).dy, 1));
          }
          expect(tester.takeException(), isNull);
        }
        expect(sizes, hero ? [32, 28.5, 25, 21.5, 18] : [34, 30, 26, 22, 18]);
        expect(
          offsets,
          orderedEquals(offsets.toList()..sort((a, b) => b.compareTo(a))),
        );
      },
    );
  }

  testWidgets('Timed LyricsPlus songwriter credits never become active', (
    tester,
  ) async {
    _phone(tester);
    final positions = StreamController<Duration>();
    addTearDown(positions.close);
    const credits = 'Writer A/Writer B/Writer C/Writer D';
    final selection = (
      document: LyricsDocument(
        trackId: _track.id,
        provider: LyricsProviderId.lyricsPlus,
        granularity: LyricsGranularity.line,
        lines: [
          LyricLine(id: 'credits', text: credits, startMs: 500, endMs: 4000),
          LyricLine(
            id: 'verse',
            text: 'First verse',
            startMs: 4500,
            endMs: 7000,
          ),
        ],
      ),
      offsetMs: 0,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(_QuietSettings.new),
          lyricsViewProvider.overrideWith(
            () => _FixtureLyrics(Future.value(selection)),
          ),
          positionProvider.overrideWith((ref) => positions.stream),
          playbackStateProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: const MaterialApp(home: Scaffold(body: LyricsView())),
      ),
    );

    Semantics semanticsFor(String line) => tester.widget<Semantics>(
      find
          .ancestor(
            of: find.text(line),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.selected != null,
            ),
          )
          .first,
    );

    positions.add(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final style = tester.widget<Text>(find.text(credits)).style;
    expect(style?.fontSize, 14);
    expect(style?.color, Colors.white38);
    expect(semanticsFor(credits).properties.selected, isFalse);
    expect(semanticsFor('First verse').properties.selected, isFalse);

    positions.add(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(semanticsFor(credits).properties.selected, isFalse);
    expect(semanticsFor('First verse').properties.selected, isTrue);
  });

  testWidgets('Mesh motion translates static orb layers and stops when still', (
    tester,
  ) async {
    Widget background({
      bool reduced = false,
      PlayerBackgroundStyle style = PlayerBackgroundStyle.dynamicMesh,
    }) => MaterialApp(
      home: DynamicMeshBackground(
        palette: ArtworkPalette.fallback,
        style: style,
        reducedMotion: reduced,
      ),
    );
    final mesh = find.byType(DynamicMeshBackground);
    final orbs = find.descendant(of: mesh, matching: find.byType(CustomPaint));
    final transforms = find.descendant(
      of: mesh,
      matching: find.byType(Transform),
    );
    double orbX() =>
        tester.widget<Transform>(transforms.first).transform.storage[12];
    await tester.pumpWidget(background());
    expect(orbs, findsNWidgets(4));
    final firstOrb = tester.widget<CustomPaint>(orbs.first);
    final initialX = orbX();
    await tester.pump(const Duration(milliseconds: 74));
    expect(orbX(), initialX);
    await tester.pump(const Duration(milliseconds: 1));
    expect(orbX(), isNot(initialX));
    expect(tester.widget<CustomPaint>(orbs.first), same(firstOrb));

    await tester.pumpWidget(background(reduced: true));
    expect(await tester.pumpAndSettle(), 1);
    expect(orbX(), initialX);
    await tester.pumpWidget(
      background(style: PlayerBackgroundStyle.ambientWash),
    );
    expect(await tester.pumpAndSettle(), 1);
    expect(orbs, findsNothing);
  });

  testWidgets('Lyrics opens and follows the preceding line during gaps', (
    tester,
  ) async {
    _phone(tester);
    final lyrics = Completer<LyricsSelection>();
    final positions = StreamController<Duration>();
    addTearDown(positions.close);
    const credits = 'Writer A / Writer B / Writer C / Writer D';
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(
            () => _QuietSettings(reducedMotion: false),
          ),
          lyricsViewProvider.overrideWith(() => _FixtureLyrics(lyrics.future)),
          positionProvider.overrideWith((ref) => positions.stream),
          playbackStateProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: const MaterialApp(home: Scaffold(body: LyricsView())),
      ),
    );
    positions.add(const Duration(milliseconds: 12500));
    await tester.pump();
    lyrics.complete((
      document: LyricsDocument(
        trackId: _track.id,
        provider: LyricsProviderId.lyricsPlus,
        granularity: LyricsGranularity.line,
        lines: [
          LyricLine(id: 'credits', text: credits, startMs: 0, endMs: 0),
          for (var i = 1; i <= 28; i++)
            LyricLine(
              id: '$i',
              text: 'Lyric $i',
              startMs: i * 1000,
              endMs: i * 1000 + 400,
            ),
        ],
      ),
      offsetMs: 0,
    ));
    await tester.pump();
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    final initialOffset = scroll.position.pixels;
    expect(initialOffset, greaterThan(0));
    expect(
      tester.getTopLeft(find.text('Lyric 12')).dy,
      inInclusiveRange(45, 360),
    );
    expect(tester.widget<Text>(find.text(credits)).style?.fontSize, 14);
    expect(
      tester.widget<Text>(find.text('Lyric 12')).style?.color,
      Colors.white.withValues(alpha: 0.36),
    );

    positions.add(const Duration(milliseconds: 17500));
    await tester.pumpAndSettle();
    final laterOffset = scroll.position.pixels;
    expect(laterOffset, greaterThan(initialOffset));
    expect(
      tester.getTopLeft(find.text('Lyric 17')).dy,
      inInclusiveRange(45, 360),
    );

    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, 140));
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, lessThan(laterOffset));
    await tester.tap(find.text('Back to current'));
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, closeTo(laterOffset, 1));
  });

  testWidgets('Search shows Top Result once and opens the track menu', (
    tester,
  ) async {
    _phone(tester);
    final top = CatalogItem(
      id: _track.id,
      kind: CatalogItemKind.track,
      title: _track.title,
      track: _track,
    );
    final video = CatalogItem(
      id: top.id,
      kind: CatalogItemKind.video,
      title: 'Duplicate video row',
      track: _track,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchHistoryProvider.overrideWith((ref) async => const []),
          libraryActionsProvider.overrideWith(_NoSearchHistoryWrites.new),
          libraryProvider.overrideWith(_EmptyFavorites.new),
          isDownloadedProvider.overrideWith((ref, id) => false),
          searchProvider.overrideWith(
            (ref, query) async => SearchResults(
              query: query.query,
              shelves: [
                CatalogShelf(title: 'Top Result', items: [top]),
                CatalogShelf(title: 'Videos', items: [video]),
                CatalogShelf(
                  title: 'Top Result',
                  items: [
                    top,
                    const CatalogItem(
                      id: 'another',
                      kind: CatalogItemKind.artist,
                      title: 'Another artist',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: SearchScreen())),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Catalog');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('Top Result'), findsOneWidget);
    expect(find.text(top.title), findsOneWidget);
    expect(find.text('Duplicate video row'), findsNothing);
    expect(find.text('More Results'), findsOneWidget);
    expect(find.text('Another artist'), findsOneWidget);
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    for (final action in [
      'Play Next',
      'Add to Playlist',
      'Start Radio',
      'Download',
    ]) {
      expect(find.text(action), findsOneWidget);
    }
  });

  testWidgets('Home skips a shelf duplicated by fallback Quick Picks', (
    tester,
  ) async {
    _phone(tester);
    final tracks = List.generate(4, (i) {
      final track = Track(
        id: 'pick-$i',
        source: TrackSource.ytMusic,
        title: 'Song $i',
      );
      return CatalogItem(
        id: track.id,
        kind: CatalogItemKind.track,
        title: track.title,
        track: track,
      );
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(_QuietSettings.new),
          roomStateProvider.overrideWith((ref) => const Stream.empty()),
          onRepeatTracksProvider.overrideWith((ref) async => const []),
          rediscoverTracksProvider.overrideWith((ref) async => const []),
          homeProvider.overrideWith(
            (ref, token) async => BrowsePage(
              shelves: [
                CatalogShelf(title: 'Song mixes', items: tracks),
                CatalogShelf(
                  title: 'Artists',
                  items: const [
                    CatalogItem(
                      id: 'artist',
                      kind: CatalogItemKind.artist,
                      title: 'Artist',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: HomeScreen())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Quick Picks'), findsOneWidget);
    for (final item in tracks) {
      expect(find.text(item.title), findsOneWidget);
    }
    await tester.scrollUntilVisible(
      find.text('Artists'),
      120,
      scrollable: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    );
    expect(find.text('Song mixes'), findsNothing);
    expect(find.text('Artists'), findsOneWidget);
  });

  testWidgets(
    'boots all five tabs with an active mini player and no layout exceptions',
    (tester) async {
      _phone(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(_QuietSettings.new),
            queueStateProvider.overrideWith(
              (ref) => Stream.value(
                QueueState(
                  entries: [QueueEntry(track: _track, lane: QueueLane.context)],
                  currentIndex: 0,
                ),
              ),
            ),
            playbackErrorsProvider.overrideWith((ref) => const Stream.empty()),
            playbackStateProvider.overrideWith((ref) => const Stream.empty()),
            positionProvider.overrideWith((ref) => Stream.value(Duration.zero)),
            audioHandlerProvider.overrideWith(
              (ref) => throw StateError('No audio engine in widget test'),
            ),
            homeProvider.overrideWith((ref, token) async => BrowsePage()),
            newReleasesProvider.overrideWith(
              (ref, token) async => BrowsePage(),
            ),
            chartsProvider.overrideWith((ref, token) async => BrowsePage()),
            moodsProvider.overrideWith((ref) async => const []),
            libraryProvider.overrideWith(_EmptyFavorites.new),
            downloadsProvider.overrideWith((ref) async => const []),
            localTracksProvider.overrideWith((ref) async => const []),
            userPlaylistsProvider.overrideWith((ref) async => const []),
            listeningHistoryProvider.overrideWith((ref) async => const []),
            onRepeatTracksProvider.overrideWith((ref) async => const []),
            rediscoverTracksProvider.overrideWith((ref) async => const []),
            listeningStatsProvider.overrideWith(
              (ref) async => ListeningStatsSummary(listenCount: 0, heardMs: 0),
            ),
            searchHistoryProvider.overrideWith((ref) async => const []),
          ],
          child: const MeusicApp(),
        ),
      );
      await tester.pumpAndSettle();
      for (final (label, section) in [
        ('Home', 'Quick Shortcuts'),
        ('Explore', 'New Releases'),
        ('Radio', 'Quick Radio Starters'),
        ('Library', 'Favorites'),
        ('Search', 'Recent Searches'),
      ]) {
        await tester.tap(
          find.descendant(
            of: find.byType(FloatingNavBar),
            matching: find.text(label),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(section), findsWidgets, reason: label);
        expect(find.text(_track.title), findsOneWidget);
        expect(tester.takeException(), isNull, reason: label);
      }
    },
  );

  testWidgets(
    'opens room, creates and approves a guest, and changes a setting',
    (tester) async {
      _phone(tester);
      final room = _Room();
      addTearDown(room.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(_QuietSettings.new),
            queueStateProvider.overrideWith(
              (ref) => Stream.value(QueueState()),
            ),
            playbackErrorsProvider.overrideWith((ref) => const Stream.empty()),
            homeProvider.overrideWith((ref, token) async => BrowsePage()),
            onRepeatTracksProvider.overrideWith((ref) async => const []),
            rediscoverTracksProvider.overrideWith((ref) async => const []),
            meAndUServiceProvider.overrideWithValue(room),
            downloadStorageProvider.overrideWith((ref) async => 1024),
          ],
          child: const MeusicApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Me & U'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Test Host');
      final create = find.text('Create Private Room');
      await tester.ensureVisible(create);
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(find.text('Synced'), findsOneWidget);
      expect(find.text('CODE123'), findsOneWidget);
      final approve = find.byTooltip('Approve');
      await tester.scrollUntilVisible(
        approve,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await Scrollable.ensureVisible(tester.element(approve), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(approve);
      await tester.pumpAndSettle();
      expect(room.decision, 'guest/true');

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Theme'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OLED Black'));
      await tester.pumpAndSettle();
      expect(find.text('OLED Black'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keeps a delayed Home continuation alive and saves section visibility',
    (tester) async {
      _phone(tester);
      final next = Completer<BrowsePage>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(_QuietSettings.new),
            queueStateProvider.overrideWith(
              (ref) => Stream.value(QueueState()),
            ),
            playbackErrorsProvider.overrideWith((ref) => const Stream.empty()),
            onRepeatTracksProvider.overrideWith((ref) async => const []),
            rediscoverTracksProvider.overrideWith((ref) async => const []),
            homeProvider.overrideWith(
              (ref, token) async => token == null
                  ? BrowsePage(continuationToken: 'page2')
                  : next.future,
            ),
          ],
          child: const MeusicApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Load More'));
      await tester.pump(const Duration(seconds: 1));
      next.complete(
        BrowsePage(
          shelves: [
            CatalogShelf(
              title: 'Second page shelf',
              items: [
                CatalogItem(
                  id: 'artist-page-2',
                  kind: CatalogItemKind.artist,
                  title: 'Second page artist',
                ),
              ],
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Second page shelf'),
        160,
        scrollable: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      expect(find.text('Second page shelf'), findsOneWidget);

      await tester.tap(find.byTooltip('Edit Home'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(SwitchListTile, 'YouTube Music'));
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Second page shelf'), findsNothing);
      expect(find.text('Quick Shortcuts'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Home resets category chips, continuations, and stale shelves on auth change',
    (tester) async {
      _phone(tester);
      tester.view.physicalSize = const Size(360, 840);
      final dio = Dio()..httpClientAdapter = _FakeAuthDio();
      addTearDown(() => dio.close(force: true));
      final gateway = FakeGoogleAuthGateway(stored: youtubeStoredSession);
      final container = ProviderContainer.test(
        overrides: [
          settingsProvider.overrideWith(_QuietSettings.new),
          httpProvider.overrideWithValue(dio),
          googleAuthGatewayProvider.overrideWithValue(gateway),
          queueStateProvider.overrideWith((ref) => Stream.value(QueueState())),
          playbackErrorsProvider.overrideWith((ref) => const Stream.empty()),
          onRepeatTracksProvider.overrideWith((ref) async => const []),
          rediscoverTracksProvider.overrideWith((ref) async => const []),
          homeProvider.overrideWith((ref, token) async {
            final scope = ref.watch(
              googleAuthProvider.select((auth) => auth.scopeKey),
            );
            if (scope == 'anonymous') {
              return BrowsePage(
                shelves: [
                  CatalogShelf(
                    title: 'Signed-out Shelf',
                    items: [
                      const CatalogItem(
                        id: 'anon-1',
                        kind: CatalogItemKind.artist,
                        title: 'Anon Artist',
                      ),
                    ],
                  ),
                ],
              );
            }
            if (token == 'pageA2') {
              return BrowsePage(
                shelves: [
                  CatalogShelf(
                    title: 'Account A Page 2',
                    items: [
                      const CatalogItem(
                        id: 'a-2',
                        kind: CatalogItemKind.artist,
                        title: 'Second Artist A',
                      ),
                    ],
                  ),
                ],
              );
            }
            return BrowsePage(
              chips: const [
                CatalogChip(title: 'Chill', browseId: 'FE_chill'),
              ],
              shelves: [
                CatalogShelf(
                  title: 'Account A Shelf',
                  items: [
                    const CatalogItem(
                      id: 'a-1',
                      kind: CatalogItemKind.artist,
                      title: 'Artist A',
                    ),
                  ],
                ),
              ],
              continuationToken: 'pageA2',
            );
          }),
          browseProvider.overrideWith((ref, req) async {
            ref.watch(googleAuthProvider.select((auth) => auth.scopeKey));
            return BrowsePage(
              shelves: [
                CatalogShelf(
                  title: 'Chill Filtered Shelf',
                  items: [
                    const CatalogItem(
                      id: 'chill-1',
                      kind: CatalogItemKind.artist,
                      title: 'Chill Artist',
                    ),
                  ],
                ),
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

      expect(find.text('Account A Shelf'), findsOneWidget);
      await tester.tap(find.text('Load More'));
      await tester.pumpAndSettle();
      final verticalScroll = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      await tester.scrollUntilVisible(
        find.text('Account A Page 2'),
        200,
        scrollable: verticalScroll,
      );
      expect(find.text('Account A Page 2'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.widgetWithText(FilterChip, 'Chill'),
        -200,
        scrollable: verticalScroll,
      );
      await tester.tap(find.widgetWithText(FilterChip, 'Chill'));
      await tester.pumpAndSettle();
      expect(find.text('Chill Filtered Shelf'), findsOneWidget);

      await container.read(googleAuthProvider.notifier).signOut();
      await tester.pumpAndSettle();
      expect(find.text('Signed-out Shelf'), findsOneWidget);
      expect(find.text('Account A Shelf'), findsNothing);
      expect(find.text('Account A Page 2'), findsNothing);
      expect(find.text('Chill Filtered Shelf'), findsNothing);
      expect(find.widgetWithText(FilterChip, 'Chill'), findsNothing);
    },
  );

  testWidgets('opens and dismisses track context from Favorites', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(_QuietSettings.new),
          queueStateProvider.overrideWith((ref) => Stream.value(QueueState())),
          playbackErrorsProvider.overrideWith((ref) => const Stream.empty()),
          homeProvider.overrideWith((ref, token) async => BrowsePage()),
          onRepeatTracksProvider.overrideWith((ref) async => const []),
          rediscoverTracksProvider.overrideWith((ref) async => const []),
          libraryProvider.overrideWith(_FixtureFavorites.new),
          isDownloadedProvider.overrideWith((ref, id) => false),
        ],
        child: const MeusicApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Favorites'));
    await tester.pumpAndSettle();
    expect(find.byType(MusicPage), findsOneWidget);
    await tester.scrollUntilVisible(find.byTooltip('Track options'), 160);
    await tester.tap(find.byTooltip('Track options'));
    await tester.pumpAndSettle();
    expect(find.text('Play Next'), findsOneWidget);
    expect(find.text('Unfavorite'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Play Next'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Me & U requires configuring a relay URL and links to Settings',
    (tester) async {
      _phone(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(_QuietSettings.new),
            queueStateProvider.overrideWith(
              (ref) => Stream.value(QueueState()),
            ),
            playbackErrorsProvider.overrideWith((ref) => const Stream.empty()),
            homeProvider.overrideWith((ref, token) async => BrowsePage()),
            onRepeatTracksProvider.overrideWith((ref) async => const []),
            rediscoverTracksProvider.overrideWith((ref) async => const []),
            downloadStorageProvider.overrideWith((ref) async => 1024),
          ],
          child: const MeusicApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Me & U'));
      await tester.pumpAndSettle();
      expect(find.text('Relay Server Required'), findsOneWidget);
      final vertical = find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .last;
      await tester.scrollUntilVisible(
        find.text('Create Private Room'),
        200,
        scrollable: vertical,
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('Create Private Room')),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      final create = find.widgetWithText(FilledButton, 'Create Private Room');
      expect(tester.widget<FilledButton>(create).onPressed, isNull);

      await tester.scrollUntilVisible(
        find.text('Open Settings'),
        -200,
        scrollable: vertical,
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('Open Settings')),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open Settings'));
      await tester.pumpAndSettle();
      final relayRow = find.text('Relay WebSocket URL');
      await tester.scrollUntilVisible(
        relayRow,
        200,
        scrollable: find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .last,
      );
      await Scrollable.ensureVisible(tester.element(relayRow), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(relayRow, findsOneWidget);
      expect(find.text('Not configured'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _FixtureFavorites extends LibraryController {
  @override
  Future<List<FavoriteRecord>> build() async => [
    FavoriteRecord(_track, DateTime(2025)),
  ];
}
