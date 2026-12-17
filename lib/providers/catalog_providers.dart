import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/result.dart';
import '../data/models/catalog_models.dart';
import 'auth_providers.dart';
import 'core_providers.dart';

T catalogValue<T>(Result<T> result) =>
    result.fold((value) => value, (error) => throw error);
typedef BrowseQuery = ({String id, String? params, String? continuation});
typedef SearchQuery = ({
  String query,
  SearchFilter filter,
  String? continuation,
});
typedef PlaylistQuery = ({String id, String? continuation});
typedef RadioQuery = ({String id, String? playlist, String? continuation});

final homeProvider = FutureProvider.autoDispose.family<BrowsePage, String?>((
  ref,
  token,
) async {
  ref.watch(googleAuthProvider.select((auth) => auth.scopeKey));
  return catalogValue(
    await (await ref.watch(catalogRepositoryProvider.future))
        .home(continuation: token),
  );
});
final browseProvider = FutureProvider.autoDispose.family<BrowsePage, BrowseQuery>((
  ref,
  request,
) async {
  ref.watch(googleAuthProvider.select((auth) => auth.scopeKey));
  return catalogValue(
    await (await ref.watch(catalogRepositoryProvider.future)).browse(
      request.id,
      params: request.params,
      continuation: request.continuation,
    ),
  );
});
final moodsProvider = FutureProvider.autoDispose<List<MoodSection>>((ref) async {
  ref.watch(googleAuthProvider.select((auth) => auth.scopeKey));
  return catalogValue(
    await (await ref.watch(catalogRepositoryProvider.future)).moods(),
  );
});
final newReleasesProvider = FutureProvider.autoDispose.family<BrowsePage, String?>((
  ref,
  token,
) async {
  ref.watch(googleAuthProvider.select((auth) => auth.scopeKey));
  return catalogValue(
    await (await ref.watch(catalogRepositoryProvider.future))
        .newReleases(continuation: token),
  );
});
final chartsProvider = FutureProvider.autoDispose.family<BrowsePage, String?>((
  ref,
  token,
) async {
  ref.watch(googleAuthProvider.select((auth) => auth.scopeKey));
  return catalogValue(
    await (await ref.watch(catalogRepositoryProvider.future))
        .charts(continuation: token),
  );
});
final searchProvider = FutureProvider.autoDispose
    .family<SearchResults, SearchQuery>((ref, request) async {
      ref.watch(googleAuthProvider.select((auth) => auth.scopeKey));
      return catalogValue(
        await (await ref.watch(catalogRepositoryProvider.future)).search(
          request.query,
          filter: request.filter,
          continuation: request.continuation,
        ),
      );
    });
final searchSuggestionsProvider = FutureProvider.autoDispose
    .family<List<SearchSuggestion>, String>((ref, input) async {
      if (input.trim().isEmpty) return const [];
      return catalogValue(
        await (await ref.watch(catalogRepositoryProvider.future))
            .suggestions(input),
      );
    });
final artistProvider = FutureProvider.autoDispose.family<ArtistDetail, String>((
  ref,
  id,
) async {
  ref.watch(googleAuthProvider.select((auth) => auth.scopeKey));
  return catalogValue(
    await (await ref.watch(catalogRepositoryProvider.future)).artist(id),
  );
});
final albumProvider = FutureProvider.autoDispose.family<AlbumDetail, String>((
  ref,
  id,
) async {
  ref.watch(googleAuthProvider.select((auth) => auth.scopeKey));
  return catalogValue(
    await (await ref.watch(catalogRepositoryProvider.future)).album(id),
  );
});
final playlistProvider = FutureProvider.autoDispose
    .family<PlaylistDetail, PlaylistQuery>((ref, request) async {
      ref.watch(googleAuthProvider.select((auth) => auth.scopeKey));
      return catalogValue(
        await (await ref.watch(catalogRepositoryProvider.future))
            .playlist(request.id, continuation: request.continuation),
      );
    });
final radioProvider = FutureProvider.autoDispose.family<BrowsePage, RadioQuery>((
  ref,
  request,
) async {
  ref.watch(googleAuthProvider.select((auth) => auth.scopeKey));
  return catalogValue(
    await (await ref.watch(catalogRepositoryProvider.future)).radio(
      request.id,
      playlistId: request.playlist,
      continuation: request.continuation,
    ),
  );
});
