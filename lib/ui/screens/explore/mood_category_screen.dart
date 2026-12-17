import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/models/catalog_models.dart';
import '../../../providers/catalog_providers.dart';
import '../../components/shimmer_placeholders.dart';
import '../screen_components.dart';

class MoodCategoryScreen extends ConsumerStatefulWidget {
  const MoodCategoryScreen({super.key, required this.mood});
  final MoodCategory mood;
  @override
  ConsumerState<MoodCategoryScreen> createState() => _MoodCategoryScreenState();
}

class _MoodCategoryScreenState extends ConsumerState<MoodCategoryScreen> {
  final _pages = Continuations<CatalogShelf>();
  late final ScrollController _scroll = ScrollController()
    ..addListener(() {
      if (!_pages.failed && nearEnd(_scroll)) _more();
    });
  BrowseQuery _query([String? token]) => (
    id: widget.mood.browseId,
    params: widget.mood.params,
    continuation: token,
  );

  void _more() {
    final cursor = ref.read(browseProvider(_query())).value?.continuationToken;
    _pages.load(
      cursor,
      (token) async {
        final page = await fetchCatalog(ref, browseProvider(_query(token)));
        return (page.shelves, page.continuationToken);
      },
      () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  void dispose() {
    _pages.reset();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.mood.browseId.isEmpty) {
      return MusicPage(
        widget.mood.title,
        children: const [ScreenMessage('Choose a mood or genre from Explore.')],
      );
    }
    final result = ref.watch(browseProvider(_query()));
    return MusicPage(
      widget.mood.title,
      controller: _scroll,
      tint: widget.mood.colorArgb == null
          ? null
          : Color(widget.mood.colorArgb!).withValues(alpha: .22),
      children: result.when(
        loading: () => [const ShimmerPlaceholders.shelf()],
        error: (_, _) => [
          ScreenMessage(
            'Could not load this category.',
            retry: () => ref.invalidate(browseProvider(_query())),
          ),
        ],
        data: (page) => [
          for (final shelf in [...page.shelves, ..._pages.items])
            CatalogCarousel(shelf),
          if (page.shelves.isEmpty && _pages.items.isEmpty)
            const ScreenMessage('Nothing here yet.'),
          _pages.footer(page.continuationToken, _more),
        ],
      ),
    );
  }
}
