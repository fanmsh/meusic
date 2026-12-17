import 'track.dart';

enum LyricsGranularity { word, line, plain, instrumental, none }

enum LyricsProviderId { lyricsPlus, unison, lrclib, ytMusic, local }

class LyricWord {
  const LyricWord({
    required this.startMs,
    required this.endMs,
    required this.text,
    this.isBackground = false,
  });
  final int startMs, endMs;
  final String text;
  final bool isBackground;

  factory LyricWord.fromJson(JsonMap json) => LyricWord(
    startMs: json['startMs'] as int,
    endMs: json['endMs'] as int,
    text: json['text'] as String,
    isBackground: json['isBackground'] as bool? ?? false,
  );
  JsonMap toJson() => {
    'startMs': startMs,
    'endMs': endMs,
    'text': text,
    'isBackground': isBackground,
  };
}

class LyricLine {
  LyricLine({
    required this.id,
    required this.text,
    this.startMs,
    this.endMs,
    Iterable<LyricWord> words = const [],
    this.agent,
    this.translation,
    this.romanization,
  }) : words = List.unmodifiable(words);

  final String id, text;
  final int? startMs, endMs;
  final List<LyricWord> words;
  final String? agent, translation, romanization;

  factory LyricLine.fromJson(JsonMap json) => LyricLine(
    id: json['id'] as String,
    text: json['text'] as String,
    startMs: json['startMs'] as int?,
    endMs: json['endMs'] as int?,
    words: (json['words'] as List<Object?>? ?? const []).map(
      (w) => LyricWord.fromJson(w as JsonMap),
    ),
    agent: json['agent'] as String?,
    translation: json['translation'] as String?,
    romanization: json['romanization'] as String?,
  );
  JsonMap toJson() => {
    'id': id,
    'text': text,
    'startMs': startMs,
    'endMs': endMs,
    'words': words.map((word) => word.toJson()).toList(),
    'agent': agent,
    'translation': translation,
    'romanization': romanization,
  };
}

class LyricsDocument {
  LyricsDocument({
    required this.trackId,
    required this.provider,
    required this.granularity,
    Iterable<LyricLine> lines = const [],
    this.language,
  }) : lines = List.unmodifiable(lines);

  final String trackId;
  final LyricsProviderId provider;
  final LyricsGranularity granularity;
  final List<LyricLine> lines;
  final String? language;

  factory LyricsDocument.fromJson(JsonMap json) => LyricsDocument(
    trackId: json['trackId'] as String,
    provider: LyricsProviderId.values.byName(json['provider'] as String),
    granularity: LyricsGranularity.values.byName(json['granularity'] as String),
    lines: (json['lines'] as List<Object?>? ?? const []).map(
      (l) => LyricLine.fromJson(l as JsonMap),
    ),
    language: json['language'] as String?,
  );
  JsonMap toJson() => {
    'trackId': trackId,
    'provider': provider.name,
    'granularity': granularity.name,
    'lines': lines.map((line) => line.toJson()).toList(),
    'language': language,
  };
}
