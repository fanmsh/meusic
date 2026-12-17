import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/lyrics_models.dart';
import '../../providers/core_providers.dart';
import '../../providers/lyrics_providers.dart';
import '../../providers/player_providers.dart';
import '../components/glass_panel.dart';
import 'sheet_pull_down.dart';

const _sources = {
  LyricsProviderId.lyricsPlus: 'LyricsPlus',
  LyricsProviderId.unison: 'Unison',
  LyricsProviderId.lrclib: 'LRCLIB',
  LyricsProviderId.ytMusic: 'YouTube Music',
};
const _granularities = {
  LyricsGranularity.word: 'Word synced',
  LyricsGranularity.line: 'Line synced',
  LyricsGranularity.plain: 'Plain lyrics',
  LyricsGranularity.instrumental: 'Instrumental',
  LyricsGranularity.none: 'Unavailable',
};

class LyricsView extends ConsumerStatefulWidget {
  const LyricsView({
    super.key,
    this.onPullDownStart,
    this.onPullDownUpdate,
    this.onPullDownEnd,
    this.onPullDownCancel,
  });

  final VoidCallback? onPullDownStart, onPullDownCancel;
  final ValueChanged<double>? onPullDownUpdate, onPullDownEnd;

  @override
  ConsumerState<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends ConsumerState<LyricsView>
    with SingleTickerProviderStateMixin {
  final _scroll = ScrollController();
  final _clock = Stopwatch()..start();
  final _animatedPosition = ValueNotifier<double>(0);
  final _keys = <LyricLine, GlobalKey>{};
  late final Ticker _ticker = createTicker(
    (_) => _animatedPosition.value = _positionNow,
  );
  double _baseMs = 0, _speed = 1;
  int _updated = 0;
  bool _interpolate = false, _following = true;
  LyricsDocument? _document;
  LyricLine? _lastAnchor;
  double get _positionNow =>
      _baseMs +
      (_interpolate
          ? (_clock.elapsedMilliseconds - _updated).clamp(0, 450) * _speed
          : 0);

  void _sync(Duration position, PlaybackState? playback) {
    _baseMs = position.inMilliseconds.toDouble();
    _updated = _clock.elapsedMilliseconds;
    _interpolate =
        playback?.playing == true &&
        playback?.processingState == AudioProcessingState.ready;
    _speed = playback?.speed ?? 1;
    _animatedPosition.value = _baseMs;
  }

  void _follow(LyricLine? line, {required bool immediate}) {
    if (line == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_following || !identical(line, _lastAnchor)) return;
      final target = _keys[line]?.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          alignment: .28,
          duration: immediate
              ? Duration.zero
              : const Duration(milliseconds: 440),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _animatedPosition.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final result = ref.watch(lyricsViewProvider);
    final selection = result.value;
    final document = result.isLoading ? null : selection?.document;
    final offset = selection?.offsetMs ?? 0;
    final playback = ref.watch(playbackStateProvider.select((s) => s.value));
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(settingsProvider.select((s) => s.reducedMotion));
    final controller = ref.read(lyricsViewProvider.notifier);
    // Sync on engine samples. Between them, repaint only the active word row.
    ref.listen(positionProvider, (_, next) {
      if (next.value case final sample?) {
        _sync(sample, ref.read(playbackStateProvider).value);
      }
    });
    ref.listen(playbackStateProvider, (previous, next) {
      final before = previous?.value;
      final after = next.value;
      if (before?.playing != after?.playing ||
          before?.speed != after?.speed ||
          before?.processingState != after?.processingState) {
        _sync(after?.updatePosition ?? Duration.zero, after);
      }
    });
    if (_updated == 0) {
      _baseMs = position.inMilliseconds.toDouble();
      _updated = _clock.elapsedMilliseconds;
      _interpolate =
          playback?.playing == true &&
          playback?.processingState == AudioProcessingState.ready;
      _speed = playback?.speed ?? 1;
    }
    final sweep =
        !reduced &&
        playback?.playing == true &&
        playback?.processingState == AudioProcessingState.ready &&
        document?.granularity == LyricsGranularity.word;
    if (sweep && !_ticker.isActive) _ticker.start();
    if (!sweep && _ticker.isActive) _ticker.stop();

    final at = position.inMilliseconds - offset;
    final lines = document?.lines ?? const <LyricLine>[];
    LyricLine? active, previous;
    for (var index = lines.length - 1; index >= 0; index--) {
      final line = lines[index];
      final start = line.startMs;
      if (start == null || start > at || _isCreditLine(index, line)) continue;
      previous ??= line;
      if (line.endMs == null || at < line.endMs!) {
        active = line;
        break;
      }
    }
    final anchor = active ?? previous;
    final newDocument = !identical(_document, document);
    if (newDocument) {
      _document = document;
      _keys.clear();
      _following = true;
      if (anchor == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              identical(_document, document) &&
              _lastAnchor == null &&
              _scroll.hasClients) {
            _scroll.jumpTo(0);
          }
        });
      }
    }
    if (newDocument || !identical(anchor, _lastAnchor)) {
      _lastAnchor = anchor;
      if (_following) _follow(anchor, immediate: reduced || newDocument);
    }
    final primaryAgent = document?.lines
        .map((line) => line.agent)
        .whereType<String>()
        .firstOrNull;

    Widget empty(
      String title, {
      bool retry = false,
      IconData icon = Icons.lyrics_outlined,
    }) => Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 34, color: Colors.white70),
            const SizedBox(height: 12),
            Text(
              title,
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            if (retry) ...[
              const SizedBox(height: 6),
              const Text(
                'Try another source or reload.',
                style: TextStyle(color: Colors.white70),
              ),
              TextButton(
                onPressed: () => ref.invalidate(lyricsViewProvider),
                child: const Text('Retry'),
              ),
            ],
          ],
        ),
      ),
    );

    final Widget body;
    if (result.isLoading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (document?.granularity == LyricsGranularity.instrumental) {
      body = empty('Instrumental', icon: Icons.music_note);
    } else if (document == null ||
        document.lines.isEmpty ||
        document.granularity == LyricsGranularity.none) {
      body = empty('Lyrics unavailable', retry: true);
    } else {
      final plain = document.granularity == LyricsGranularity.plain;
      body = Stack(
        children: [
          LayoutBuilder(
            builder: (context, constraints) =>
                NotificationListener<UserScrollNotification>(
                  onNotification: (notification) {
                    if (notification.direction != ScrollDirection.idle &&
                        _following &&
                        !plain) {
                      setState(() => _following = false);
                    }
                    return false;
                  },
                  child: SingleChildScrollView(
                    controller: _scroll,
                    physics: widget.onPullDownUpdate == null
                        ? null
                        : SheetPullDown.physics,
                    padding: EdgeInsets.fromLTRB(
                      24,
                      28,
                      24,
                      plain ? 32 : (constraints.maxHeight * .55).clamp(32, 400),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (index, line) in document.lines.indexed)
                          _Line(
                            key: _keys.putIfAbsent(line, GlobalKey.new),
                            line: line,
                            active: identical(active, line),
                            plain: plain,
                            credit: _isCreditLine(index, line),
                            reduced: reduced,
                            trailing:
                                line.agent != null &&
                                line.agent != primaryAgent,
                            offset: offset,
                            animatedPosition: _animatedPosition,
                            position: at,
                            wordSync:
                                document.granularity == LyricsGranularity.word,
                            onTap: line.startMs == null
                                ? null
                                : () async {
                                    try {
                                      await (await ref.read(
                                        audioHandlerProvider.future,
                                      )).seek(
                                        Duration(
                                          milliseconds: line.startMs! + offset,
                                        ),
                                      );
                                    } catch (_) {
                                      if (context.mounted) {
                                        showMeusicMessage(
                                          context,
                                          'Could not seek.',
                                        );
                                      }
                                    }
                                  },
                          ),
                      ],
                    ),
                  ),
                ),
          ),
          if (!_following)
            Positioned(
              bottom: 14,
              left: 0,
              right: 0,
              child: Center(
                child: GlassPanel(
                  child: TextButton.icon(
                    icon: const Icon(Icons.my_location, size: 17),
                    label: const Text('Back to current'),
                    onPressed: () {
                      setState(() => _following = true);
                      _follow(anchor ?? active, immediate: reduced);
                    },
                  ),
                ),
              ),
            ),
        ],
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GlassPanel(
            radius: 18,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  Expanded(
                    child: PopupMenuButton<LyricsProviderId>(
                      tooltip: 'Lyrics source',
                      onSelected: controller.switchProvider,
                      itemBuilder: (_) => [
                        for (final source in _sources.entries)
                          CheckedPopupMenuItem(
                            value: source.key,
                            checked: document?.provider == source.key,
                            child: Text(source.value),
                          ),
                      ],
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final compact = constraints.maxWidth < 80;
                          if (compact) {
                            return const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Icon(Icons.lyrics_outlined, size: 17),
                            );
                          }
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.lyrics_outlined, size: 17),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _sources[document?.provider] ??
                                            (document?.provider ==
                                                    LyricsProviderId.local
                                                ? 'Local lyrics'
                                                : 'Source'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      if (document != null)
                                        Text(
                                          _granularities[document.granularity]!,
                                          style: const TextStyle(
                                            fontSize: 10,
                                            color: Colors.white70,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const Icon(Icons.expand_more, size: 16),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 25, child: VerticalDivider(width: 12)),
                  IconButton(
                    tooltip: 'Decrease lyrics timing offset',
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 44,
                    ),
                    onPressed: document == null || offset <= -2000
                        ? null
                        : () => controller.saveOffset(offset - 100),
                    icon: const Icon(Icons.remove, size: 18),
                  ),
                  Text(
                    '${offset > 0 ? '+' : ''}${(offset / 1000).toStringAsFixed(1)}s',
                    style: const TextStyle(fontSize: 13),
                  ),
                  IconButton(
                    tooltip: 'Increase lyrics timing offset',
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 44,
                    ),
                    onPressed: document == null || offset >= 2000
                        ? null
                        : () => controller.saveOffset(offset + 100),
                    icon: const Icon(Icons.add, size: 18),
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: SheetPullDown(
            onStart: widget.onPullDownStart,
            onUpdate: widget.onPullDownUpdate,
            onEnd: widget.onPullDownEnd,
            onCancel: widget.onPullDownCancel,
            child: body,
          ),
        ),
      ],
    );
  }
}

bool _isCreditLine(int index, LyricLine line) {
  if (index > 1) return false;
  if ('/'.allMatches(line.text).length >= 3 ||
      (index == 0 && (line.startMs ?? 0) == 0 && line.endMs == 0)) {
    return true;
  }
  final text = line.text.trim().toLowerCase();
  return text.startsWith('written by ') ||
      text.startsWith('lyricist:') ||
      text.startsWith('composer:');
}

final _rtl = RegExp(r'[\u0591-\u07FF\uFB1D-\uFDFD\uFE70-\uFEFC]');

class _Line extends StatelessWidget {
  const _Line({
    super.key,
    required this.line,
    required this.active,
    required this.plain,
    required this.credit,
    required this.reduced,
    required this.trailing,
    required this.offset,
    required this.animatedPosition,
    required this.position,
    required this.wordSync,
    this.onTap,
  });

  final LyricLine line;
  final bool active, plain, credit, reduced, trailing, wordSync;
  final int offset, position;
  final ValueNotifier<double> animatedPosition;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final words = line.words.where((word) => !word.isBackground).toList();
    final background = line.words.where((word) => word.isBackground).toList();
    final style = TextStyle(
      fontSize: credit ? 14 : (plain ? 24 : 32),
      height: 1.12,
      fontWeight: credit ? FontWeight.w500 : FontWeight.w800,
      color: credit
          ? Colors.white38
          : (active || plain
                ? Colors.white
                : Colors.white.withValues(alpha: 0.36)),
    );
    final bgStyle = style.copyWith(
      fontSize: 20,
      color: active ? const Color(0xFFE6C9D8) : const Color(0x90E6C9D8),
    );
    final direction = _rtl.hasMatch(line.text)
        ? TextDirection.rtl
        : TextDirection.ltr;
    final alignment = trailing ? TextAlign.end : TextAlign.start;
    Widget content(double time) {
      final lead = words.isEmpty && background.isNotEmpty ? '' : line.text;
      return Column(
        crossAxisAlignment: trailing
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (lead.isNotEmpty)
            if (active && wordSync && !credit && words.isNotEmpty)
              _timedText(
                lead,
                words,
                style,
                alignment,
                time,
                reduced,
                direction,
              )
            else
              Text(lead, style: style, textAlign: alignment),
          if (background.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: active && wordSync
                  ? _timedText(
                      null,
                      background,
                      bgStyle,
                      alignment,
                      time,
                      reduced,
                      direction,
                    )
                  : Text(
                      background.map((word) => word.text.trim()).join(' '),
                      style: bgStyle,
                      textAlign: alignment,
                    ),
            ),
          for (final text in [
            line.romanization,
            line.translation,
          ].whereType<String>())
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                text,
                textDirection: _rtl.hasMatch(text)
                    ? TextDirection.rtl
                    : TextDirection.ltr,
                textAlign: alignment,
                style: TextStyle(
                  fontSize: 15,
                  color: active || plain ? Colors.white70 : Colors.white54,
                ),
              ),
            ),
        ],
      );
    }

    return Semantics(
      selected: active,
      button: onTap != null,
      child: Directionality(
        textDirection: direction,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: EdgeInsets.symmetric(
              vertical: credit ? 6 : 13,
              horizontal: 4,
            ),
            child: AnimatedScale(
              alignment:
                  (trailing
                          ? AlignmentDirectional.centerEnd
                          : AlignmentDirectional.centerStart)
                      .resolve(direction),
              scale: active || plain || credit ? 1 : .96,
              duration: reduced
                  ? Duration.zero
                  : const Duration(milliseconds: 230),
              curve: Curves.easeOut,
              child: active && wordSync && !reduced
                  ? ValueListenableBuilder<double>(
                      valueListenable: animatedPosition,
                      builder: (_, at, _) =>
                          content(at == 0 ? position.toDouble() : at - offset),
                    )
                  : content(position.toDouble()),
            ),
          ),
        ),
      ),
    );
  }

  Widget _timedText(
    String? original,
    List<LyricWord> words,
    TextStyle style,
    TextAlign align,
    double at,
    bool reduced,
    TextDirection direction,
  ) {
    final spans = <InlineSpan>[];
    var offset = 0;
    for (final (index, word) in words.indexed) {
      final text = word.text.trim();
      final match = original?.indexOf(text, offset) ?? -1;
      if (match >= offset) {
        spans.add(TextSpan(text: original!.substring(offset, match)));
        offset = match + text.length;
      } else if (index > 0) {
        spans.add(const TextSpan(text: ' '));
      }
      final progress =
          ((at - word.startMs) / (word.endMs - word.startMs).clamp(1, 60000))
              .clamp(0.0, 1.0);
      // Keep long fragments in the paragraph so Unicode line breaking works.
      if (progress == 0 ||
          progress == 1 ||
          reduced ||
          text.contains('-') ||
          text.runes.length > 12) {
        spans.add(
          TextSpan(
            text: text,
            style: style.copyWith(
              color: Color.lerp(
                style.color!.withValues(alpha: .44),
                style.color,
                reduced && progress > 0 ? 1 : progress,
              ),
            ),
          ),
        );
      } else {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: ShaderMask(
              blendMode: BlendMode.srcIn,
              shaderCallback: (bounds) => LinearGradient(
                begin: AlignmentDirectional.centerStart.resolve(direction),
                end: AlignmentDirectional.centerEnd.resolve(direction),
                colors: [style.color!, style.color!.withValues(alpha: .44)],
                stops: [(progress - .05).clamp(0, 1), progress],
              ).createShader(bounds),
              child: Text(text, style: style),
            ),
          ),
        );
      }
    }
    if (original != null && offset < original.length) {
      spans.add(TextSpan(text: original.substring(offset)));
    }
    return Text.rich(
      TextSpan(style: style, children: spans),
      textAlign: align,
    );
  }
}
