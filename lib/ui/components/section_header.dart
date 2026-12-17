import 'package:material_ui/material_ui.dart';

import '../../core/theme/meusic_theme.dart';

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.onSeeAll});
  final String title;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(
      start: 16,
      end: 8,
      top: 12,
      bottom: 4,
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontSize: 22, fontWeight: FontWeight.w800),
          ),
        ),
        if (onSeeAll != null)
          TextButton(
            onPressed: onSeeAll,
            child: Text(
              'See All ›',
              style: TextStyle(color: MeusicTheme.activeHighlight(context)),
            ),
          ),
      ],
    ),
  );
}
