import 'dart:math';

import 'package:xml/xml.dart';

import '../innertube/json_read.dart';
import '../models/lyrics_models.dart';
import '../models/track.dart';

class LyricsParsers {
  const LyricsParsers(this.trackId, this.provider, {this.durationMs});
  final String trackId;
  final LyricsProviderId provider;
  final int? durationMs;

  LyricsDocument document(
    LyricsGranularity granularity, [
    List<LyricLine> lines = const [],
    String? language,
  ]) => LyricsDocument(
    trackId: trackId,
    provider: provider,
    granularity: granularity,
    lines: lines,
    language: language,
  );
  LyricsDocument plain(String text) {
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    return document(
      lines.isEmpty ? LyricsGranularity.none : LyricsGranularity.plain,
      [for (final (i, line) in lines.indexed) LyricLine(id: '$i', text: line)],
    );
  }

  static final _stamp = RegExp(r'^(\d+):([0-5]?\d)(?:[.:](\d{1,3}))?$');
  static final _lrc = RegExp(r'\[(\d+:[0-5]?\d(?:[.:]\d{1,3})?)\]');
  static final _enhanced = RegExp(r'<(\d+:[0-5]?\d(?:[.:]\d{1,3})?)>');

  static final _duet = RegExp(r'^\s*(v1|v2|M|F|D):\s*');
  static final _entity = RegExp(
    r'&(apos|quot|lt|gt|amp|#[0-9]+|#[xX][0-9a-fA-F]+);',
  );

  static String _decodeEntities(String text) => text.replaceAllMapped(_entity, (
    match,
  ) {
    final value = match[1]!;
    const named = {'apos': "'", 'quot': '"', 'lt': '<', 'gt': '>', 'amp': '&'};
    if (named[value] case final decoded?) return decoded;
    final hex = value[1].toLowerCase() == 'x';
    final code = int.tryParse(
      value.substring(hex ? 2 : 1),
      radix: hex ? 16 : 10,
    );
    if (code == null ||
        code <= 0 ||
        code > 0x10FFFF ||
        (code >= 0xD800 && code <= 0xDFFF)) {
      return match[0]!;
    }
    return String.fromCharCode(code);
  });

  static int? _lrcTime(String? value) {
    final m = _stamp.firstMatch(value ?? '');
    if (m == null) return null;
    return int.parse(m[1]!) * 60000 +
        int.parse(m[2]!) * 1000 +
        int.parse((m[3] ?? '0').padRight(3, '0'));
  }

  LyricsDocument lrc(String input) {
    final lines =
        <
          ({int start, String content, int shift, int ordinal, String? agent})
        >[];
    final offset =
        int.tryParse(
          RegExp(
                r'\[offset:([+-]?\d+)\]',
                caseSensitive: false,
              ).firstMatch(input)?.group(1) ??
              '',
        ) ??
        0;
    for (final line in input.split(RegExp(r'\r?\n'))) {
      final tags = _lrc.allMatches(line).toList();
      if (tags.isEmpty ||
          line.substring(0, tags.first.start).trim().isNotEmpty) {
        continue;
      }
      final raw = line.substring(tags.last.end);
      final duet = _duet.firstMatch(raw);
      final content = raw.substring(duet?.end ?? 0);
      if (content.replaceAll(_enhanced, '').trim().isEmpty) continue;
      final first = _lrcTime(tags.first[1])!;
      for (final tag in tags) {
        final timestamp = _lrcTime(tag[1])!;
        lines.add((
          start: max(0, timestamp + offset),
          content: content,
          shift: timestamp - first + offset,
          ordinal: lines.length,
          agent: duet?[1],
        ));
      }
    }
    lines.sort(
      (a, b) => a.start == b.start
          ? a.ordinal.compareTo(b.ordinal)
          : a.start.compareTo(b.start),
    );
    var nextStart = durationMs;
    var lineStart = -1;
    int? lineEnd;
    final output = <LyricLine>[];
    for (var i = lines.length - 1; i >= 0; i--) {
      final line = lines[i];
      if (line.start != lineStart) {
        lineEnd = nextStart;
        nextStart = lineStart = line.start;
      }
      final tags = _enhanced.allMatches(line.content).toList();
      int? end = lineEnd;
      if (tags.isNotEmpty && tags.last.end == line.content.length) {
        end = _lrcTime(tags.last[1])! + line.shift;
      }
      end = max(line.start, end ?? line.start + 4000);
      final words = <LyricWord>[];
      for (final (index, tag) in tags.indexed) {
        final start = max(line.start, _lrcTime(tag[1])! + line.shift);
        final next = index + 1 < tags.length ? tags[index + 1] : null;
        final fragment = _decodeEntities(
          line.content.substring(tag.end, next?.start),
        );
        if (fragment.trim().isEmpty) continue;
        final stop = max(
          start,
          next != null ? _lrcTime(next[1])! + line.shift : end,
        );
        words.add(LyricWord(startMs: start, endMs: stop, text: fragment));
      }
      output.add(
        LyricLine(
          id: '$i',
          text: _decodeEntities(line.content.replaceAll(_enhanced, '')).trim(),
          agent: line.agent,
          startMs: line.start,
          endMs: end,
          words: words,
        ),
      );
    }
    return _timed(output.reversed.toList());
  }

  static int? ttmlTime(String? value) {
    if (value == null) return null;
    final s = value.trim();
    if (s.endsWith('ms')) {
      return _finiteMs(double.tryParse(s.substring(0, s.length - 2)));
    }
    if (s.endsWith('s')) {
      final seconds = double.tryParse(s.substring(0, s.length - 1));
      return seconds == null ? null : _finiteMs(seconds * 1000);
    }
    final parts = s.split(':');
    if (parts.length < 2 || parts.length > 3) return null;
    double total = 0;
    for (final part in parts) {
      final n = double.tryParse(part);
      if (n == null || !n.isFinite || n < 0) return null;
      total = total * 60 + n;
    }
    return _finiteMs(total * 1000);
  }

  static int? _finiteMs(double? v) =>
      v != null && v.isFinite && v >= 0 ? v.round() : null;
  static String? _attr(XmlElement element, String name, [String? namespace]) {
    for (final a in element.attributes) {
      if (a.name.local == name &&
          (namespace == null ||
              a.name.namespaceUri == namespace ||
              (namespace == _ttm && a.name.prefix == 'ttm'))) {
        return a.value;
      }
    }
    return null;
  }

  static const _ttm = 'http://www.w3.org/ns/ttml#metadata';
  static String? _role(XmlElement e) =>
      _attr(e, 'role', _ttm) ?? _attr(e, 'role');
  static bool _isMeta(XmlElement e) =>
      const {'x-translation', 'x-roman', 'x-romanization'}.contains(_role(e));

  LyricsDocument ttml(String input) {
    try {
      final root = XmlDocument.parse(input).rootElement;
      final lines = <LyricLine>[];
      final translated = <String, String>{}, romanized = <String, String>{};
      for (final e in root.descendantElements) {
        if (e.name.local != 'text') continue;
        final id = _attr(e, 'for');
        if (id == null) continue;
        final ancestorNames = e.ancestors.whereType<XmlElement>().map(
          (a) => a.name.local.toLowerCase(),
        );
        if (ancestorNames.any((a) => a.startsWith('translat'))) {
          translated[id] = e.innerText.trim();
        }
        if (ancestorNames.any(
          (a) => a.startsWith('transliter') || a.startsWith('roman'),
        )) {
          romanized[id] = e.innerText.trim();
        }
      }
      for (final p in root.descendantElements.where(
        (e) => e.name.local == 'p',
      )) {
        final id = _attr(p, 'id') ?? _attr(p, 'key') ?? lines.length.toString();
        final words = <LyricWord>[];
        final lead = StringBuffer();
        final bgText = StringBuffer();
        String? translation = translated[id], roman = romanized[id];
        final start = ttmlTime(_attr(p, 'begin'));
        final duration = ttmlTime(_attr(p, 'dur'));
        final end =
            ttmlTime(_attr(p, 'end')) ??
            (start != null && duration != null ? start + duration : null);

        void scan(
          XmlElement node,
          bool background,
          int? parentStart,
          int? parentEnd,
        ) {
          for (final child in node.children) {
            if (child is XmlText || child is XmlCDATA) {
              (background ? bgText : lead).write(child.value);
              continue;
            }
            if (child is! XmlElement) continue;
            if (_isMeta(child)) {
              if (_role(child) == 'x-translation') {
                translation = child.innerText.trim();
              } else {
                roman = child.innerText.trim();
              }
              continue;
            }
            if (child.name.local == 'br') {
              (background ? bgText : lead).write('\n');
              continue;
            }
            final bg = background || _role(child) == 'x-bg';
            final ownStart = ttmlTime(_attr(child, 'begin'));
            final begin = ownStart ?? parentStart;
            final dur = ttmlTime(_attr(child, 'dur'));
            final stop =
                ttmlTime(_attr(child, 'end')) ??
                (begin != null && dur != null ? begin + dur : parentEnd);
            final buffer = bg ? bgText : lead;
            final before = buffer.length;
            final wordCount = words.length;
            scan(child, bg, begin, stop);
            if (child.name.local == 'span' &&
                (ownStart != null || dur != null) &&
                begin != null &&
                stop != null &&
                stop >= begin &&
                words.length == wordCount) {
              final fragment = buffer.toString().substring(before);
              if (fragment.trim().isNotEmpty) {
                words.add(
                  LyricWord(
                    startMs: begin,
                    endMs: stop,
                    text: fragment,
                    isBackground: bg,
                  ),
                );
              }
            }
          }
        }

        scan(p, _role(p) == 'x-bg', start, end);
        final text = lead.toString().trim().isNotEmpty
            ? lead.toString().trim()
            : bgText.toString().trim();
        if (text.isEmpty) continue;
        words.sort((a, b) => a.startMs.compareTo(b.startMs));
        final agent =
            _attr(p, 'agent', _ttm) ??
            p.ancestors
                .whereType<XmlElement>()
                .map((e) => _attr(e, 'agent', _ttm))
                .whereType<String>()
                .firstOrNull;
        lines.add(
          LyricLine(
            id: id,
            text: text,
            startMs: start ?? words.firstOrNull?.startMs,
            endMs:
                end ??
                (words.isEmpty ? null : words.map((w) => w.endMs).reduce(max)),
            words: words,
            agent: agent,
            translation: translation,
            romanization: roman,
          ),
        );
      }
      return _timed(lines, language: _attr(root, 'lang'));
    } on XmlException {
      return document(LyricsGranularity.none);
    } on StateError {
      return document(LyricsGranularity.none);
    }
  }

  LyricsDocument kpoe(Object? payload) {
    final root = object(payload);
    final data = object(root['data']);
    final rows = array(
      root['lyrics'] ??
          root['lines'] ??
          data['lyrics'] ??
          data['lines'] ??
          payload,
    );
    if (root['instrumental'] == true ||
        data['instrumental'] == true ||
        string(root['type'] ?? data['type'])?.toLowerCase() == 'instrumental') {
      return document(LyricsGranularity.instrumental);
    }
    final output = <LyricLine>[];
    int? startOf(JsonMap row) => number(
      row['startMs'] ?? row['time'] ?? row['startTime'] ?? row['start'],
    )?.round();
    int? stopOf(JsonMap row, int? start) {
      final end = number(row['endMs'] ?? row['endTime'] ?? row['end'])?.round();
      final length = number(row['durationMs'] ?? row['duration'])?.round();
      return end ?? (start != null && length != null ? start + length : null);
    }

    bool isBg(JsonMap row) =>
        row['isBackground'] == true ||
        row['background'] == true ||
        object(row['element'])['isBackground'] == true ||
        const {'bg', 'background', 'x-bg'}.contains(row['role']);
    void phrases(
      Object? raw,
      List<LyricWord> words, {
      bool background = false,
      int? fallbackEnd,
    }) {
      final fragments = array(raw).map(object).toList();
      for (final (i, word) in fragments.indexed) {
        final begin = startOf(word);
        final next = i + 1 < fragments.length
            ? startOf(fragments[i + 1])
            : fallbackEnd;
        final end = stopOf(word, begin) ?? next ?? begin;
        final text = string(word['text'] ?? word['word'] ?? word['syllable']);
        if (begin != null &&
            end != null &&
            text != null &&
            begin >= 0 &&
            end >= begin) {
          words.add(
            LyricWord(
              startMs: begin,
              endMs: end,
              text: text,
              isBackground: background || isBg(word),
            ),
          );
        }
      }
    }

    for (final (i, raw) in rows.indexed) {
      final row = object(raw);
      final element = object(row['element']);
      final begin = startOf(row);
      final end = stopOf(row, begin);
      final words = <LyricWord>[];
      phrases(
        row['syllabus'] ?? row['syllables'] ?? row['words'],
        words,
        background: isBg(row),
        fallbackEnd: end,
      );
      final background = row['backgroundVocals'] ?? row['background'];
      for (final part in array(
        background is List ? background : [background],
      )) {
        final bg = object(part);
        phrases(
          bg['syllabus'] ?? bg['syllables'] ?? bg['words'] ?? [bg],
          words,
          background: true,
          fallbackEnd: end,
        );
      }
      final sentence =
          string(row['text'] ?? row['line']) ??
          string(
            words.where((w) => !w.isBackground).map((w) => w.text).join(),
          ) ??
          string(words.map((w) => w.text).join());
      if (sentence == null || sentence.trim().isEmpty) continue;
      words.sort((a, b) => a.startMs.compareTo(b.startMs));
      output.add(
        LyricLine(
          id: string(element['key']) ?? '$i',
          text: sentence,
          startMs: begin ?? words.firstOrNull?.startMs,
          endMs:
              end ??
              (words.isEmpty ? null : words.map((w) => w.endMs).reduce(max)),
          words: words,
          agent: string(row['agent'] ?? row['voice'] ?? element['singer']),
          translation:
              textOf(row['translation']) ??
              string(object(row['translation'])['text']),
          romanization:
              string(row['romanization']) ??
              string(object(row['transliteration'])['text']),
        ),
      );
    }
    return _timed(
      output,
      language: string(
        root['language'] ??
            data['language'] ??
            object(root['metadata'] ?? data['metadata'])['language'],
      ),
    );
  }

  LyricsDocument _timed(List<LyricLine> lines, {String? language}) {
    final order = lines.indexed.toList()
      ..sort((a, b) {
        final comparison = (a.$2.startMs ?? 0).compareTo(b.$2.startMs ?? 0);
        return comparison == 0 ? a.$1.compareTo(b.$1) : comparison;
      });
    final level = lines.isEmpty
        ? LyricsGranularity.none
        : lines.any((l) => l.words.isNotEmpty)
        ? LyricsGranularity.word
        : lines.any((l) => l.startMs != null)
        ? LyricsGranularity.line
        : LyricsGranularity.plain;
    return document(level, order.map((e) => e.$2).toList(), language);
  }
}
