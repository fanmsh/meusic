import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/meusic_assets.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/track.dart';
import '../../providers/artwork_providers.dart';

class ArtworkImage extends ConsumerWidget {
  const ArtworkImage({
    super.key,
    this.source,
    this.track,
    this.size,
    this.radius = 8,
    this.artist = false,
    this.fit = BoxFit.cover,
  });

  final String? source;
  final Track? track;
  final double? size;
  final double radius;
  final bool artist;
  final BoxFit fit;

  static String? sourceFor(Track track) =>
      track.artworkUrl ??
      track.album?.artworkUrl ??
      (track.source == TrackSource.local &&
              track.localUri?.startsWith('content://') == true
          ? track.localUri
          : null);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final address = source ?? (track == null ? null : sourceFor(track!));
    Widget fallback() => Image.asset(
      artist ? MeusicAssets.placeholderArtist : MeusicAssets.placeholderAlbum,
      fit: fit,
      width: double.infinity,
      height: double.infinity,
      excludeFromSemantics: true,
    );
    Widget loadingBox() => ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
    );
    final scheme = Uri.tryParse(address ?? '')?.scheme;
    final Widget child;
    if (address == null || address.isEmpty) {
      child = fallback();
    } else if (scheme == 'http' || scheme == 'https') {
      final sizedAddress = MeusicFormatters.highResThumbnail(
        address,
        targetSize: size != null && size! <= 72 ? 226 : 544,
      );
      Widget networkImage(String url, {required Widget Function() onError}) =>
          CachedNetworkImage(
            imageUrl: url,
            fit: fit,
            width: double.infinity,
            height: double.infinity,
            placeholder: (_, _) => loadingBox(),
            errorWidget: (_, _, _) => onError(),
          );
      child = networkImage(
        sizedAddress,
        onError: sizedAddress == address
            ? fallback
            : () => networkImage(address, onError: fallback),
      );
    } else {
      final artwork = ref.watch(artworkSourceProvider(address));
      final provider = artwork.value;
      child = provider == null
          ? (artwork.isLoading ? loadingBox() : fallback())
          : Image(
              image: provider,
              fit: fit,
              width: double.infinity,
              height: double.infinity,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => fallback(),
            );
    }
    return SizedBox(
      width: size,
      height: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: child,
      ),
    );
  }
}
