import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/formatters.dart';
import '../data/models/track.dart';
import 'core_providers.dart';

final _contentArtworkCacheProvider = Provider((ref) => <String, Uint8List>{});

final artworkSourceProvider = FutureProvider.autoDispose
    .family<ImageProvider?, String>((ref, source) async {
      final uri = Uri.tryParse(source);
      switch (uri?.scheme) {
        case 'https':
        case 'http':
          return CachedNetworkImageProvider(
            MeusicFormatters.highResThumbnail(source),
          );
        case 'content':
          final cache = ref.watch(_contentArtworkCacheProvider);
          final cached = cache.remove(source);
          if (cached != null) {
            cache[source] = cached;
            return MemoryImage(cached);
          }
          try {
            final service = await ref.watch(localAudioServiceProvider.future);
            final id = uri!.pathSegments.lastOrNull ?? source;
            final isAlbumArt = uri.pathSegments.contains('albumart');
            final bytes = await service.getAlbumArtBytes(
              Track(
                id: 'LOCAL:$id',
                source: TrackSource.local,
                title: '',
                localUri: source,
              ),
              artworkUri: isAlbumArt ? source : null,
            );
            if (bytes == null || bytes.isEmpty) return null;
            if (bytes.length <= 1024 * 1024) {
              cache[source] = bytes;
              if (cache.length > 32) cache.remove(cache.keys.first);
            }
            return MemoryImage(bytes);
          } on Exception {
            return null;
          }
        case 'file':
          return FileImage(File.fromUri(uri!));
        default:
          if (source.startsWith('assets/')) return AssetImage(source);
          return FileImage(File(source));
      }
    });
