import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meusic/core/constants/innertube_clients.dart';
import 'package:meusic/core/theme/artwork_palette.dart';
import 'package:meusic/core/utils/formatters.dart';
import 'package:meusic/data/models/catalog_models.dart';
import 'package:meusic/data/models/track.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'track JSON preserves metadata and copyWith can clear a nullable field',
    () {
      final credits = [const ArtistRef(id: 'artist', name: 'Artist')];
      final track = Track(
        id: 'track',
        source: TrackSource.local,
        title: 'Track',
        artists: credits,
        album: const AlbumRef(id: 'album', title: 'Album'),
        localUri: 'content://media/audio/1',
      );
      credits.clear();
      expect(track.artists.single.name, 'Artist');
      expect(() => track.artists.clear(), throwsUnsupportedError);
      expect(Track.fromJson(track.toJson()).toJson(), track.toJson());
      expect(track.copyWith(localUri: null).localUri, isNull);
      expect(track.copyWith(title: 'Updated'), track);
    },
  );

  test(
    'duration and thumbnail formatting preserve meaning and restrict hosts',
    () {
      expect(MeusicFormatters.duration(const Duration(seconds: 222)), '3:42');
      expect(MeusicFormatters.duration(const Duration(seconds: -75)), '-1:15');
      expect(
        MeusicFormatters.duration(const Duration(hours: 1, seconds: 8)),
        '1:00:08',
      );
      expect(
        MeusicFormatters.highResThumbnail(
          'https://lh3.googleusercontent.com/photo=w60-h60?x=1',
        ),
        'https://lh3.googleusercontent.com/photo=w544-h544-l90-rj?x=1',
      );
      expect(
        MeusicFormatters.highResThumbnail('https://example.com/photo=w60-h60'),
        'https://example.com/photo=w60-h60',
      );
    },
  );

  test(
    'Google thumbnails accept a smaller target without changing the query',
    () {
      const original = 'https://yt3.ggpht.com/photo=w60-h60?x=1';
      expect(
        MeusicFormatters.highResThumbnail(original, targetSize: 226),
        'https://yt3.ggpht.com/photo=w226-h226-l90-rj?x=1',
      );
      expect(
        MeusicFormatters.highResThumbnail(original, targetSize: 544),
        MeusicFormatters.highResThumbnail(original),
      );
    },
  );

  test('InnerTube separates API identity from signed CDN request defaults', () {
    final headers = InnerTubeClients.webRemix.apiHeaders();
    expect(headers['X-YouTube-Client-Name'], '67');
    expect(headers['X-YouTube-Client-Version'], '1.20260707.12.00');
    expect(InnerTubeClients.searchParams[SearchFilter.all], isNull);
    expect(
      InnerTubeClients.cdnHeaders(
        Uri.parse('https://r1.googlevideo.com/v?c=ANDROID_VR&cver=1.43.32'),
      ),
      {'User-Agent': InnerTubeClients.androidVrLegacy.userAgent},
    );
    final browser = InnerTubeClients.cdnHeaders(
      Uri.parse('https://r1.googlevideo.com/v?c=WEB_REMIX'),
    );
    expect(browser, {
      'User-Agent': InnerTubeClients.browserUserAgent,
      'Origin': InnerTubeClients.musicOrigin,
      'Referer': '${InnerTubeClients.musicOrigin}/',
    });
    expect(
      InnerTubeClients.cdnHeaders(
        Uri.parse('https://notgooglevideo.com/v?c=WEB'),
      ),
      isEmpty,
    );
  });

  test(
    'artwork sampling caches a non-fallback palette with white-text contrast',
    () async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawColor(const ui.Color(0xFF44CC22), ui.BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(16, 16);
      picture.dispose();
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      image.dispose();
      final provider = MemoryImage(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );

      final palette = await ArtworkPaletteExtractor.fromImageProvider(provider);
      expect(palette, isNot(same(ArtworkPalette.fallback)));
      expect(palette.meshColors, hasLength(4));
      for (final color in [
        palette.primary,
        palette.secondary,
        palette.accent,
        palette.surfaceWash,
        ...palette.meshColors,
      ]) {
        expect(
          1.05 / (color.computeLuminance() + .05),
          greaterThanOrEqualTo(4.5),
        );
      }
      expect(
        await ArtworkPaletteExtractor.fromImageProvider(provider),
        same(palette),
      );
    },
  );
}
