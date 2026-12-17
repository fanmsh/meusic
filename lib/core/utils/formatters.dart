import 'package:intl/intl.dart';

import '../../data/models/track.dart';

abstract final class MeusicFormatters {
  static String duration(Duration duration) {
    final total = duration.inSeconds.abs();
    final seconds = (total % 60).toString().padLeft(2, '0');
    final minutes = total ~/ 60;
    final sign = duration.isNegative && total != 0 ? '-' : '';
    if (minutes < 60) return '$sign$minutes:$seconds';
    return '$sign${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}:$seconds';
  }

  /// Only transforms Google image hosts that accept path sizing directives.
  static String highResThumbnail(String url, {int targetSize = 544}) {
    final uri = Uri.tryParse(url);
    if (uri == null || !const {'http', 'https'}.contains(uri.scheme)) {
      return url;
    }
    final host = uri.host.toLowerCase();
    if (!(host == 'googleusercontent.com' ||
            host.endsWith('.googleusercontent.com') ||
            host == 'ggpht.com' ||
            host.endsWith('.ggpht.com')) ||
        uri.path.isEmpty) {
      return url;
    }
    final path = uri.path.replaceFirst(RegExp(r'=[^/]*$'), '');
    return uri
        .replace(path: '$path=w$targetSize-h$targetSize-l90-rj')
        .toString();
  }

  static String compactNumber(num value, {String? locale}) =>
      NumberFormat.compact(locale: locale).format(value);

  static String artistList(Iterable<ArtistRef> artists) => artists
      .map((artist) => artist.name.trim())
      .where((name) => name.isNotEmpty)
      .join(', ');
}
