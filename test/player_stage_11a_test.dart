import 'package:audio_service/audio_service.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:meusic/audio/meusic_audio_handler.dart';
import 'package:meusic/core/theme/meusic_theme.dart';
import 'package:meusic/data/lyrics/lyrics_repository.dart';
import 'package:meusic/data/models/lyrics_models.dart';
import 'package:meusic/data/models/queue_models.dart';
import 'package:meusic/data/models/settings_models.dart';
import 'package:meusic/data/models/track.dart';
import 'package:meusic/providers/core_providers.dart';
import 'package:meusic/providers/library_providers.dart';
import 'package:meusic/providers/lyrics_providers.dart';
import 'package:meusic/providers/player_providers.dart';
import 'package:meusic/ui/player/lyrics_view.dart';
import 'package:meusic/ui/player/now_playing_screen.dart';
import 'package:meusic/ui/player/queue_view.dart';
import 'package:meusic/ui/screens/screen_components.dart';
import 'package:meusic/ui/shell/meusic_shell.dart';
import 'package:meusic/ui/shell/mini_player.dart';

final _track = Track(
  id: 'current',
  source: TrackSource.local,
  title: 'Current song',
  durationMs: 120000,
);

class _Settings extends SettingsController {
  _Settings(this.initial);
  final MeusicSettings initial;

  @override
  MeusicSettings build() => initial;
  @override
  void update(MeusicSettings Function(MeusicSettings) change) {
    state = change(state);
  }
}

class _Lyrics extends LyricsController {
  _Lyrics(this.document);
  final LyricsDocument document;

  @override
  Future<LyricsSelection> build() async => (document: document, offsetMs: 0);
}

class _Handler extends BaseAudioHandler implements MeusicAudioHandler {
  _Handler(this.queueState) {
    playbackState.add(PlaybackState(playing: true, updatePosition: position));
  }

  @override
  QueueState queueState;
  @override
  Duration position = const Duration(seconds: 22);
  @override
  Duration get duration => const Duration(minutes: 2);
  int pauses = 0, plays = 0, starts = 0, skips = 0;

  @override
  Future<void> pause() async {
    pauses++;
    playbackState.add(playbackState.value.copyWith(playing: false));
  }

  @override
  Future<void> play() async {
    plays++;
    playbackState.add(playbackState.value.copyWith(playing: true));
  }

  @override
  Future<void> skipToNext() async => skips++;

  @override
  Future<void> setQueueAndPlay(Iterable<Track> tracks, {int index = 0}) async {
    starts++;
    position = Duration.zero;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final queue = QueueState(
    currentIndex: 0,
    shuffleEnabled: true,
    repeatMode: RepeatMode.all,
    entries: [
      QueueEntry(track: _track, lane: QueueLane.context),
      for (var i = 0; i < 18; i++)
        QueueEntry(
          track: Track(
            id: 'next-$i',
            source: TrackSource.local,
            title: 'Next $i',
          ),
          lane: QueueLane.user,
        ),
    ],
  );

  Future<ProviderContainer> pumpShell(
    WidgetTester tester, {
    MeusicSettings? settings,
    bool expanded = true,
    double height = 760,
    _Handler? handler,
  }) async {
    tester.view.physicalSize = Size(390, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final document = LyricsDocument(
      trackId: _track.id,
      provider: LyricsProviderId.local,
      granularity: LyricsGranularity.line,
      lines: [LyricLine(id: '1', text: 'Current lyric preview', startMs: 0)],
    );
    final container = ProviderContainer.test(
      overrides: [
        settingsProvider.overrideWith(
          () => _Settings(settings ?? MeusicSettings()),
        ),
        queueStateProvider.overrideWith((ref) => Stream.value(queue)),
        playbackErrorsProvider.overrideWith((ref) => const Stream.empty()),
        playbackStateProvider.overrideWith((ref) => const Stream.empty()),
        positionProvider.overrideWith(
          (ref) => Stream.value(const Duration(seconds: 1)),
        ),
        activeLeaseProvider.overrideWith((ref) => Stream.value(null)),
        audioHandlerProvider.overrideWith(
          (ref) async => handler ?? _Handler(queue),
        ),
        isFavoriteProvider.overrideWith((ref, id) => false),
        isDownloadedProvider.overrideWith((ref, id) => false),
        lyricsViewProvider.overrideWith(() => _Lyrics(document)),
      ],
    );
    container.read(playerExpandedProvider.notifier).setExpanded(expanded);
    final router = GoRouter(
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) =>
              MeusicShell(navigationShell: shell),
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/',
                  builder: (context, state) =>
                      Scaffold(body: TrackRows([_track])),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          theme: MeusicTheme.dark,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('player center and mini player track the finger and settle', (
    tester,
  ) async {
    final container = await pumpShell(tester);
    final player = find.byType(NowPlayingScreen);
    final mini = find.byType(MiniPlayer);
    final pull = await tester.startGesture(tester.getCenter(player));
    await pull.moveBy(const Offset(0, 48));
    await tester.pump();
    expect(tester.getTopLeft(player).dy, closeTo(48, 1));
    expect(container.read(playerExpandedProvider), isTrue);
    await pull.moveBy(const Offset(0, 126));
    await pull.up();
    await tester.pumpAndSettle();
    expect(player, findsNothing);
    expect(mini.hitTestable(), findsOneWidget);
    expect(container.read(playerExpandedProvider), isFalse);

    final push = await tester.startGesture(
      tester.getTopLeft(mini) + const Offset(85, 30),
    );
    await push.moveBy(const Offset(0, -60));
    await tester.pump();
    expect(tester.getTopLeft(player).dy, closeTo(700, 1));
    expect(container.read(playerExpandedProvider), isFalse);
    await push.moveBy(const Offset(0, -110));
    await push.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(player).dy, 0);
    expect(container.read(playerExpandedProvider), isTrue);

    final cancel = await tester.startGesture(tester.getCenter(player));
    await cancel.moveBy(const Offset(0, 60));
    await cancel.cancel();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(player).dy, 0);
  });

  testWidgets(
    'preview opens lyrics and queue shows badges, repeat note and fresh scroll',
    (tester) async {
      final container = await pumpShell(tester);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Icon && widget.semanticLabel == 'Shuffle on',
        ),
        findsOneWidget,
      );
      expect(find.text('All'), findsOneWidget);
      await tester.tap(find.text('Current lyric preview'));
      await tester.pumpAndSettle();
      expect(find.byType(LyricsView), findsOneWidget);

      final lyricsList = find.descendant(
        of: find.byType(LyricsView),
        matching: find.byType(SingleChildScrollView),
      );
      await tester.drag(lyricsList, const Offset(0, 220));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingScreen), findsNothing);

      container.read(playerExpandedProvider.notifier).setExpanded(true);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Up Next Queue'));
      await tester.pumpAndSettle();
      expect(find.byType(QueueView), findsOneWidget);
      expect(find.text('Repeat All'), findsOneWidget);
      expect(
        find.text('Autoplay is paused while Repeat is active.'),
        findsOneWidget,
      );
      final list = find.byType(ReorderableListView);
      final listPosition = tester
          .widget<ReorderableListView>(list)
          .scrollController!;
      listPosition.jumpTo(340);
      await tester.pump();
      await tester.tap(find.byTooltip('Player'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Up Next Queue'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ReorderableListView>(list).scrollController!.offset,
        0,
      );

      await tester.drag(list, const Offset(0, 220));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingScreen), findsNothing);

      container
          .read(settingsProvider.notifier)
          .update((s) => s.copyWith(showLyricPreview: false));
      container.read(playerExpandedProvider.notifier).setExpanded(true);
      await tester.pumpAndSettle();
      expect(find.text('Current lyric preview'), findsNothing);
    },
  );

  testWidgets(
    'short player overscroll dismisses and horizontal artwork swipe skips',
    (tester) async {
      final handler = _Handler(queue);
      await pumpShell(tester, height: 475, handler: handler);
      final art = find.byKey(const ValueKey('player-artwork'));
      await tester.drag(art, const Offset(-90, 0));
      await tester.pumpAndSettle();
      expect(handler.skips, 1);
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      await tester.drag(art, const Offset(0, 170));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingScreen), findsNothing);
    },
  );

  testWidgets(
    'tracks keep-awake with the open sheet and gates manual haptics',
    (tester) async {
      const window = MethodChannel('com.meusic.app/window_flags');
      final awake = <Object?>[];
      final haptics = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        window,
        (call) async => awake.add(call.arguments),
      );
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments);
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(window, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });
      final container = await pumpShell(
        tester,
        expanded: false,
        settings: MeusicSettings(
          keepScreenOn: true,
          hapticsEnabled: false,
          hidePlayerHandle: true,
        ),
      );
      expect(awake, isEmpty);
      await tester.tapAt(
        tester.getTopLeft(find.byType(MiniPlayer)) + const Offset(85, 30),
      );
      await tester.pumpAndSettle();
      expect(awake, [true]);
      expect(haptics, isEmpty);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.constraints ==
                  const BoxConstraints.tightFor(width: 38, height: 5),
        ),
        findsNothing,
      );
      container
          .read(settingsProvider.notifier)
          .update((s) => s.copyWith(keepScreenOn: false));
      await tester.pumpAndSettle();
      expect(awake, [true, false]);
      container
          .read(settingsProvider.notifier)
          .update((s) => s.copyWith(keepScreenOn: true, hapticsEnabled: true));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close Now Playing'));
      await tester.pumpAndSettle();
      expect(awake, [true, false, true, false]);
      expect(haptics, ['HapticFeedbackType.lightImpact']);
      container.read(playerExpandedProvider.notifier).setExpanded(true);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      expect(awake, [true, false, true, false, true, false]);
    },
  );

  testWidgets('tap on the active track row pauses and resumes in place', (
    tester,
  ) async {
    final handler = _Handler(queue);
    await pumpShell(tester, expanded: false, handler: handler);
    final row = find.descendant(
      of: find.byType(TrackRows),
      matching: find.text(_track.title),
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(handler.pauses, 1);
    expect(handler.starts, 0);
    expect(handler.position, const Duration(seconds: 22));
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(handler.plays, 1);
    expect(handler.starts, 0);
    expect(handler.position, const Duration(seconds: 22));
  });

  testWidgets(
    'active RTL word-synced lyrics wrap long and hyphenated fragments',
    (tester) async {
      const line = 'שלום superlongunbrokenfragment-extraordinarilylong';
      final document = LyricsDocument(
        trackId: _track.id,
        provider: LyricsProviderId.local,
        granularity: LyricsGranularity.word,
        lines: [
          LyricLine(
            id: 'rtl',
            text: line,
            startMs: 0,
            endMs: 4000,
            words: const [
              LyricWord(startMs: 0, endMs: 500, text: 'שלום'),
              LyricWord(
                startMs: 500,
                endMs: 4000,
                text: 'superlongunbrokenfragment-extraordinarilylong',
              ),
            ],
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(() => _Settings(MeusicSettings())),
            playbackStateProvider.overrideWith((ref) => const Stream.empty()),
            positionProvider.overrideWith(
              (ref) => Stream.value(const Duration(seconds: 1)),
            ),
            lyricsViewProvider.overrideWith(() => _Lyrics(document)),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: Center(child: SizedBox(width: 248, child: LyricsView())),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final rich = find.descendant(
        of: find.text(line, findRichText: true),
        matching: find.byType(RichText),
        matchRoot: true,
      );
      final paragraph = tester.renderObject<RenderParagraph>(rich);
      expect(paragraph.textDirection, TextDirection.rtl);
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: line.length),
      );
      expect(boxes.map((box) => box.top).toSet(), hasLength(greaterThan(1)));
      expect(
        boxes.every(
          (box) => box.left >= -1 && box.right <= paragraph.size.width + 1,
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
