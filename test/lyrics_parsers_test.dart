import 'package:flutter_test/flutter_test.dart';
import 'package:meusic/data/lyrics/lyrics_parsers.dart';
import 'package:meusic/data/models/lyrics_models.dart';

void main() {
  const parse = LyricsParsers(
    'song',
    LyricsProviderId.local,
    durationMs: 10000,
  );
  test('TTML namespaces, duet, nested background, duration and readings', () {
    final result = parse.ttml('''
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:m="http://www.w3.org/ns/ttml#metadata"
    xmlns:i="http://music.apple.com/lyric-ttml-internal" xml:lang="en">
<head><metadata><m:agent xml:id="v1"/><m:agent xml:id="v2"/>
  <i:translations><i:translation><i:text for="L1">Translated</i:text></i:translation></i:translations>
  <i:transliterations><i:transliteration><i:text for="L1">Reading</i:text></i:transliteration></i:transliterations>
</metadata></head>
<body><div m:agent="v1">
<p begin="00:00:01.000" dur="2s" i:key="L1"><span begin="1s" dur="500ms">Lead</span><span m:role="x-bg" begin="1.6s" end="2.5s"><span begin="1.6s" dur="900ms">echo</span></span></p>
<p begin="3s" end="4s" m:agent="v2">Answer</p>
</div></body></tt>''');
    expect(result.granularity, LyricsGranularity.word);
    expect(result.language, 'en');
    final lead = result.lines.first;
    expect(
      (lead.startMs, lead.endMs, lead.text, lead.agent),
      (1000, 3000, 'Lead', 'v1'),
    );
    expect((lead.translation, lead.romanization), ('Translated', 'Reading'));
    expect(
      lead.words.map((w) => (w.startMs, w.endMs, w.text, w.isBackground)),
      [(1000, 1500, 'Lead', false), (1600, 2500, 'echo', true)],
    );
    expect(result.lines.last.agent, 'v2');
  });

  test('malformed and empty TTML do not crash', () {
    expect(parse.ttml('<tt><p>').granularity, LyricsGranularity.none);
    expect(parse.ttml('').lines, isEmpty);
  });

  test('KPOE lyric syllabus and background vocals preserve timing', () {
    final result = parse.kpoe({
      'lyrics': [
        {
          'time': 100,
          'duration': 600,
          'text': 'hello',
          'syllabus': [
            {'time': 100, 'duration': 120, 'text': 'hel'},
            {'time': 220, 'duration': 150, 'text': 'lo'},
          ],
          'backgroundVocals': [
            {
              'words': [
                {'startMs': 370, 'endMs': 600, 'text': 'ah'},
              ],
            },
          ],
        },
      ],
    });
    final line = result.lines.single;
    expect(result.granularity, LyricsGranularity.word);
    expect((line.startMs, line.endMs), (100, 700));
    expect(line.words.map((w) => (w.startMs, w.endMs, w.isBackground)), [
      (100, 220, false),
      (220, 370, false),
      (370, 600, true),
    ]);
  });

  test('Enhanced LRC uses end markers and preserves syllable whitespace', () {
    final result = parse.lrc('[00:01.00]<00:01.00>Go <00:01.25>now<00:01.80>');
    final line = result.lines.single;
    expect(result.granularity, LyricsGranularity.word);
    expect(line.text, 'Go now');
    expect(line.endMs, 1800);
    expect(line.words.map((w) => (w.startMs, w.endMs, w.text)), [
      (1000, 1250, 'Go '),
      (1250, 1800, 'now'),
    ]);
  });

  test(
    'standard LRC sorts repeated timestamps, uses next start and offset',
    () {
      final result = parse.lrc(
        '[ti:fixture]\n[offset:+100]\n[00:03][00:01.25]Chorus\n[00:02]Verse',
      );
      expect(result.granularity, LyricsGranularity.line);
      expect(result.lines.map((l) => (l.startMs, l.endMs, l.text)), [
        (1350, 2100, 'Chorus'),
        (2100, 3100, 'Verse'),
        (3100, 10000, 'Chorus'),
      ]);
    },
  );

  test('LRC decodes entities once and preserves duet agents', () {
    final result = parse.lrc(
      '[00:01]v1: <00:01.00>&apos;Go <00:01.40>&#39;now<00:01.80>\n'
      '[00:02]v2: &amp;apos; &quot; &lt;3&gt; &amp;\n'
      '[00:03]M: &#65;&#x1F3B5;\n'
      '[00:04]F: &lt;00:01&gt; &#xD800;\n'
      '[00:05]D: Together',
    );
    expect(result.lines.map((line) => (line.agent, line.text)), [
      ('v1', "'Go 'now"),
      ('v2', '&apos; " <3> &'),
      ('M', 'A\u{1F3B5}'),
      ('F', '<00:01> &#xD800;'),
      ('D', 'Together'),
    ]);
    expect(result.lines.first.words.map((word) => word.text), ["'Go ", "'now"]);
  });

  test('plain lines have no synthetic timing and instrumental is separate', () {
    final plain = parse.plain(' First \r\n\r\nSecond ');
    expect(plain.granularity, LyricsGranularity.plain);
    expect(plain.lines.map((l) => (l.text, l.startMs, l.endMs)), [
      ('First', null, null),
      ('Second', null, null),
    ]);
    expect(parse.plain('   ').granularity, LyricsGranularity.none);
    expect(
      parse.kpoe({'instrumental': true}).granularity,
      LyricsGranularity.instrumental,
    );
  });
}
