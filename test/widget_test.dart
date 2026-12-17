import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meusic/app.dart';
import 'package:meusic/data/models/catalog_models.dart';
import 'package:meusic/data/models/lyrics_models.dart';
import 'package:meusic/data/models/queue_models.dart';
import 'package:meusic/data/models/settings_models.dart';
import 'package:meusic/data/models/track.dart';
import 'package:meusic/providers/catalog_providers.dart';
import 'package:meusic/providers/core_providers.dart';
import 'package:meusic/providers/library_providers.dart';
import 'package:meusic/providers/lyrics_providers.dart';
import 'package:meusic/providers/player_providers.dart';
import 'package:meusic/ui/player/now_playing_screen.dart';
import 'package:meusic/ui/screens/library/playlist_detail_screen.dart';
import 'package:meusic/ui/shell/floating_nav_bar.dart';
import 'package:meusic/ui/shell/mini_player.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _QuietSettings extends SettingsController {
  @override
  MeusicSettings build() => MeusicSettings(reducedMotion: true);
}

class _TestLyrics extends LyricsController {
  @override
  Future<void> saveOffset(int offsetMs) async {
    final document = state.requireValue!.document;
    state = AsyncData((document: document, offsetMs: offsetMs));
  }

  @override
  Future<void> switchProvider(LyricsProviderId provider) async {
    final previous = state.requireValue!;
    state = AsyncData((
      document: LyricsDocument(
        trackId: 'current',
        provider: provider,
        granularity: LyricsGranularity.line,
        lines: [
          LyricLine(
            id: 'line',
            text: 'A line-synced lyric',
            startMs: 0,
            endMs: 2000,
          ),
        ],
      ),
      offsetMs: previous.offsetMs,
    ));
  }

  @override
  Future<({LyricsDocument document, int offsetMs})> build() async => (
    document: LyricsDocument(
      trackId: 'current',
      provider: LyricsProviderId.lyricsPlus,
      granularity: LyricsGranularity.word,
      lines: [
        LyricLine(
          id: 'line',
          text: 'A timed lyric',
          startMs: 0,
          endMs: 2000,
          words: const [
            LyricWord(startMs: 0, endMs: 2000, text: 'A timed lyric'),
          ],
        ),
      ],
    ),
    offsetMs: 0,
  );
}

Finder _tab(String label) => find.descendant(
  of: find.byType(FloatingNavBar),
  matching: find.text(label),
);

void main() {
  testWidgets('launches the OLED shell and retains nested tab routes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          homeProvider.overrideWith((ref, token) async => BrowsePage()),
          databaseProvider.overrideWith(
            (ref) => throw StateError('No database in widget test'),
          ),
          queueStateProvider.overrideWith((ref) => Stream.value(QueueState())),
          playbackErrorsProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: const MeusicApp(themeMode: AppThemeMode.oled),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Quick Shortcuts'), findsOneWidget);
    final context = tester.element(find.text('Quick Shortcuts'));
    expect(Theme.of(context).scaffoldBackgroundColor, Colors.black);
    expect(Theme.of(context).colorScheme.surfaceContainer, Colors.black);
    expect(Theme.of(context).colorScheme.onPrimary, Colors.white);

    await tester.tap(_tab('Library'));
    await tester.pump();
    final pill = find.descendant(
      of: find.byType(FloatingNavBar),
      matching: find.byType(FractionallySizedBox),
    );
    final pillStart = tester.getCenter(pill).dx;
    await tester.pump(const Duration(milliseconds: 90));
    final pillMid = tester.getCenter(pill).dx;
    expect(pillMid, greaterThan(pillStart));
    await tester.pumpAndSettle();
    expect(tester.getCenter(pill).dx, greaterThan(pillMid));

    await tester.tap(find.text('Favorites'));
    await tester.pump();
    await tester.pump();
    final detail = find.byType(PlaylistDetailScreen);
    final route = ModalRoute.of(tester.element(detail))! as PageRoute;
    expect(route.settings, isA<CustomTransitionPage<void>>());
    expect(route.transitionDuration, const Duration(milliseconds: 320));
    expect(route.reverseTransitionDuration, const Duration(milliseconds: 260));
    final detailStart = tester.getTopLeft(detail).dx;
    await tester.pump(const Duration(milliseconds: 100));
    final detailMid = tester.getTopLeft(detail).dx;
    expect(detailMid, inExclusiveRange(0, detailStart));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(detail).dx, closeTo(0, .001));
    expect(detail, findsOneWidget);
    await tester.tap(_tab('Search'));
    await tester.pump();
    final field = find.byType(TextField);
    final searchStart = tester.getTopLeft(field).dx;
    await tester.pump(const Duration(milliseconds: 130));
    final searchMid = tester.getTopLeft(field).dx;
    expect(searchMid, lessThan(searchStart));
    await tester.pumpAndSettle();
    await tester.enterText(field, 'Retained search');
    final searchController = tester.widget<TextField>(field).controller;
    await tester.tap(_tab('Library'));
    await tester.pumpAndSettle();
    expect(detail, findsOneWidget);
    await tester.tap(_tab('Search'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller, same(searchController));
    expect(searchController?.text, 'Retained search');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'mini player enters, crossfades tracks, and exits with the queue',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final queue = StreamController<QueueState>();
      addTearDown(queue.close);
      QueueState playing(String id, String title) => QueueState(
        entries: [
          QueueEntry(
            track: Track(id: id, source: TrackSource.local, title: title),
            lane: QueueLane.context,
          ),
        ],
        currentIndex: 0,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            homeProvider.overrideWith((ref, token) async => BrowsePage()),
            onRepeatTracksProvider.overrideWith((ref) async => const []),
            rediscoverTracksProvider.overrideWith((ref) async => const []),
            queueStateProvider.overrideWith((ref) => queue.stream),
            playbackErrorsProvider.overrideWith((ref) => const Stream.empty()),
            playbackStateProvider.overrideWith((ref) => const Stream.empty()),
            positionProvider.overrideWith((ref) => const Stream.empty()),
            audioHandlerProvider.overrideWith(
              (ref) => throw StateError('Fake engine'),
            ),
          ],
          child: const MeusicApp(),
        ),
      );
      final mini = find.byType(MiniPlayer);
      expect(mini, findsNothing);
      queue.add(playing('first', 'First song'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(mini, findsOneWidget);
      final entering = tester.getTopLeft(mini).dy;
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(mini).dy, lessThan(entering));

      queue.add(playing('second', 'Second song'));
      await tester.pump();
      await tester.pump();
      expect(find.text('First song'), findsOneWidget);
      expect(find.text('Second song'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('First song'), findsNothing);

      queue.add(QueueState());
      await tester.pump();
      await tester.pump();
      expect(find.text('Second song'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(mini, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('expands playback and switches between lyrics and queue', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final current = Track(
      id: 'current',
      source: TrackSource.local,
      title: 'Current song',
      durationMs: 120000,
    );
    final next = Track(
      id: 'next',
      source: TrackSource.local,
      title: 'Next song',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          homeProvider.overrideWith((ref, token) async => BrowsePage()),
          databaseProvider.overrideWith(
            (ref) => throw StateError('No database in widget test'),
          ),
          settingsProvider.overrideWith(_QuietSettings.new),
          queueStateProvider.overrideWith(
            (ref) => Stream.value(
              QueueState(
                entries: [
                  QueueEntry(track: current, lane: QueueLane.context),
                  QueueEntry(track: next, lane: QueueLane.user),
                ],
                currentIndex: 0,
              ),
            ),
          ),
          audioHandlerProvider.overrideWith(
            (ref) => throw StateError('Fake engine'),
          ),
          playbackErrorsProvider.overrideWith((ref) => const Stream.empty()),
          playbackStateProvider.overrideWith((ref) => const Stream.empty()),
          activeLeaseProvider.overrideWith((ref) => Stream.value(null)),
          positionProvider.overrideWith(
            (ref) => Stream.value(const Duration(seconds: 1)),
          ),
          isFavoriteProvider.overrideWith((ref, id) => false),
          isDownloadedProvider.overrideWith((ref, id) => false),
          lyricsViewProvider.overrideWith(_TestLyrics.new),
        ],
        child: const MeusicApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Current song'));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    await tester.tap(find.byTooltip('Synced Lyrics'));
    await tester.pumpAndSettle();
    expect(find.text('A timed lyric', findRichText: true), findsOneWidget);
    await tester.tap(find.byTooltip('Increase lyrics timing offset'));
    await tester.pump();
    expect(find.text('+0.1s'), findsOneWidget);
    await tester.tap(find.byTooltip('Lyrics source'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<LyricsProviderId>, 'LRCLIB'),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('A line-synced lyric', findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Up Next Queue'));
    await tester.pumpAndSettle();
    expect(find.text('Next song'), findsOneWidget);
    expect(find.text('Play Next'), findsOneWidget);
    expect(find.text('Save Queue as Playlist'), findsOneWidget);
    await tester.tap(find.byTooltip('Close Now Playing'));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
