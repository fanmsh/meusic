import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/result.dart';
import '../data/auth/google_auth_service.dart';
import '../data/models/catalog_models.dart';
import '../data/youtube/youtube_data_api.dart';
import 'catalog_providers.dart';
import 'core_providers.dart';

final googleAuthGatewayProvider = Provider<GoogleAuthGateway>(
  (ref) => PluginGoogleAuthGateway(),
);

final youtubeDataApiProvider = Provider<YouTubeDataApi>(
  (ref) => YouTubeDataApi(ref.watch(httpProvider)),
);

final googleAuthProvider =
    NotifierProvider<GoogleAuthController, GoogleAuthState>(
      GoogleAuthController.new,
    );

final class GoogleAuthState {
  const GoogleAuthState({
    this.status = GoogleAuthStatus.signedOut,
    this.profile,
    this.hasYoutubeScope = false,
    this.error,
  });

  final GoogleAuthStatus status;
  final GoogleAccountProfile? profile;
  final bool hasYoutubeScope;
  final String? error;

  bool get isSignedIn => status == GoogleAuthStatus.signedIn && profile != null;
}

class GoogleAuthController extends Notifier<GoogleAuthState> {
  late Future<void> _startup;
  bool _busy = false;

  @override
  GoogleAuthState build() {
    _startup = _hydrate();
    return const GoogleAuthState();
  }

  Future<String> _clientId() async {
    await ref.read(settingsProvider.notifier).hydrated;
    return ref.mounted
        ? ref.read(settingsProvider).googleServerClientId.trim()
        : '';
  }

  Future<void> _hydrate() async {
    try {
      final id = await _clientId();
      if (!ref.mounted || _busy || id.isEmpty) return;
      final session = await ref
          .read(googleAuthGatewayProvider)
          .attemptSilentSignIn(serverClientId: id);
      if (ref.mounted && !_busy && session != null) {
        state = _signedIn(session);
      }
    } on Exception {
      // Startup must stay quiet. An explicit sign-in can surface setup errors.
    }
  }

  GoogleAuthState _signedIn(GoogleAuthSession session) => GoogleAuthState(
    status: GoogleAuthStatus.signedIn,
    profile: session.profile,
    hasYoutubeScope: session.hasYoutubeScope,
  );

  void _invalidatePlaylists() {
    ref.invalidate(youtubeAccountPlaylistsProvider);
    ref.invalidate(youtubeAccountPlaylistProvider);
  }

  Future<bool> signIn() async {
    if (_busy) return false;
    _busy = true;
    state = const GoogleAuthState(status: GoogleAuthStatus.signingIn);
    try {
      await _startup;
      if (!ref.mounted) return false;
      final id = await _clientId();
      if (!ref.mounted) return false;
      final session = await ref
          .read(googleAuthGatewayProvider)
          .signIn(serverClientId: id);
      if (!ref.mounted) return false;
      state = session == null ? const GoogleAuthState() : _signedIn(session);
      return session != null;
    } catch (error) {
      if (ref.mounted) {
        state = GoogleAuthState(
          error: error is GoogleSignInConfigFailure
              ? error.message
              : 'Could not sign in with Google. Please try again.',
        );
      }
      return false;
    } finally {
      _busy = false;
      if (ref.mounted) _invalidatePlaylists();
    }
  }

  Future<void> signOut() async {
    if (_busy) return;
    _busy = true;
    state = const GoogleAuthState();
    try {
      await _startup;
      if (ref.mounted) await ref.read(googleAuthGatewayProvider).signOut();
    } catch (_) {
      if (ref.mounted) {
        state = const GoogleAuthState(
          error: 'Meusic cleared your session, but Google sign-out did not finish. Please try again.',
        );
      }
    } finally {
      _busy = false;
      if (ref.mounted) _invalidatePlaylists();
    }
  }

  Future<String> requireAccessToken({bool interactive = false}) async {
    final session = state;
    if (session.isSignedIn) {
      final token = await ref
          .read(googleAuthGatewayProvider)
          .getAccessToken(interactive: interactive);
      if (ref.mounted &&
          identical(state, session) &&
          token != null &&
          token.isNotEmpty) {
        return token;
      }
    }
    throw const AuthRequiredFailure();
  }
}

// Account/configuration failures need a user action, not background retries.
Duration? _youtubeRetry(int retryCount, Object error) => null;

final youtubeAccountPlaylistsProvider = FutureProvider.autoDispose
    .family<BrowsePage, String?>((ref, token) async {
      if (!ref.watch(googleAuthProvider).isSignedIn) return BrowsePage();
      final api = ref.watch(youtubeDataApiProvider);
      final access = await ref
          .read(googleAuthProvider.notifier)
          .requireAccessToken();
      return catalogValue(
        await api.fetchMyPlaylists(accessToken: access, pageToken: token),
      );
    }, retry: _youtubeRetry);

final youtubeAccountPlaylistProvider = FutureProvider.autoDispose
    .family<PlaylistDetail, PlaylistQuery>((ref, request) async {
      ref.watch(googleAuthProvider);
      final api = ref.watch(youtubeDataApiProvider);
      final access = await ref
          .read(googleAuthProvider.notifier)
          .requireAccessToken();
      return catalogValue(
        await api.fetchPlaylistDetail(
          accessToken: access,
          playlistId: request.id,
          pageToken: request.continuation,
        ),
      );
    }, retry: _youtubeRetry);
