import 'package:material_ui/material_ui.dart';

import 'artwork_image.dart';

enum MediaCardStyle { square, artist, quickPick, editorial }

class MediaCard extends StatelessWidget {
  const MediaCard({
    super.key,
    required this.title,
    this.subtitle,
    this.artworkUrl,
    this.onTap,
    this.style = MediaCardStyle.square,
  });
  final String title;
  final String? subtitle, artworkUrl;
  final VoidCallback? onTap;
  final MediaCardStyle style;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final artist = style == MediaCardStyle.artist;
    final artwork = ArtworkImage(
      source: artworkUrl,
      size: style == MediaCardStyle.quickPick ? 54 : null,
      artist: artist,
      radius: artist ? 999 : 12,
    );
    Widget label({bool overlay = false}) => Column(
      crossAxisAlignment: artist
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style:
              (overlay
                      ? theme.textTheme.headlineSmall
                      : theme.textTheme.titleSmall)
                  ?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: overlay ? Colors.white : null,
                  ),
        ),
        if (subtitle case final text?)
          Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: overlay ? Colors.white70 : null,
            ),
          ),
      ],
    );

    final child = switch (style) {
      MediaCardStyle.square || MediaCardStyle.artist => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: artist
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          AspectRatio(aspectRatio: 1, child: artwork),
          const SizedBox(height: 7),
          label(),
        ],
      ),
      MediaCardStyle.quickPick => ColoredBox(
        color: theme.colorScheme.surfaceContainer,
        child: Row(
          children: [
            SizedBox.square(dimension: 54, child: artwork),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: label(),
              ),
            ),
          ],
        ),
      ),
      MediaCardStyle.editorial => AspectRatio(
        aspectRatio: 1.65,
        child: Stack(
          fit: StackFit.expand,
          children: [
            artwork,
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.black87],
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: label(overlay: true),
            ),
          ],
        ),
      ),
    };
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        children: [
          child,
          if (onTap != null)
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(onTap: onTap),
              ),
            ),
        ],
      ),
    );
  }
}
