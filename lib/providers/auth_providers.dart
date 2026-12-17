import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/result.dart';
import '../data/auth/google_auth_service.dart';
import '../data/models/catalog_models.dart';
import 'catalog_providers.dart';
import 'core_providers.dart';

final googleAuthGatewayProvider = Provider<GoogleAuthGateway>(
  (ref) => MethodChannelGoogleAuthGateway(),
);

final googleAuthProvider =
    NotifierProvider<GoogleAuthController, GoogleAuthState>(
      GoogleAuthController.new,
    );

final class GoogleAuthState {
  const GoogleAuthState({
    this.status = GoogleAuthStatus.signedOut,
    this.profile,
    this.isBrandAccount = false,
    this.scopeKey = 'anonymous',
    this.error,
  });

  final GoogleAuthStatus status;
  final GoogleAccountProfile? profile;
  final bool isBrandAccount;
  final String scopeKey;
  final String? error;

  bool get isSignedIn =>
      profile != null &&
      (status == GoogleAuthStatus.signedIn ||
          status == GoogleAuthStatus.signingIn);
}

class GoogleAuthController extends Notifier<GoogleAuthState> {
  late Future<void> _localHydration;
  bool _busy = false;
  int _generation = 0;
  YouTubeSession? _activeSession;

  @override
  GoogleAuthState build() {
    _localHydration = _hydrateLocal();
    return const GoogleAuthState();
  }

  GoogleAuthState _signedIn(YouTubeSession session) => GoogleAuthState(
    status: GoogleAuthStatus.signedIn,
    profile: session.profile,
    isBrandAccount: session.isBrandAccount,
    scopeKey: session.scopeKey,
  );

  void _invalidateAccountDependentProviders() {
    ref.invalidate(homeProvider);
    ref.invalidate(browseProvider);
    ref.invalidate(youtubeAccountPlaylistsProvider);
    ref.invalidate(youtubeAccountPlaylistProvider);
  }

  Future<bool> _applySession(
    YouTubeSession? session, {
    required int expectedGen,
  }) async {
    final client = await ref.read(innerTubeProvider.future);
    if (!ref.mounted || expectedGen != _generation) return false;
    client.onAuthExpired = (scopeKey, message) {
      unawaited(
        handleAuthExpired(expectedScopeKey: scopeKey, message: message),
      );
    };
    _activeSession = session;
    client.setSession(session);
    final repo = await ref.read(catalogRepositoryProvider.future);
    if (!ref.mounted || expectedGen != _generation) return false;
    repo.clearCache();
    try {
      final dbAsync = ref.read(databaseProvider);
      if (dbAsync.hasValue) {
        await dbAsync.requireValue.clearStreamCache();
      }
    } catch (_) {
      // Stream cache clear is best effort on auth changes.
    }
    return ref.mounted && expectedGen == _generation;
  }

  Future<void> _hydrateLocal() async {
    final gen = _generation;
    try {
      final stored = await ref
          .read(googleAuthGatewayProvider)
          .loadStoredSession();
      if (!ref.mounted || gen != _generation || stored == null) {
        return;
      }
      if (!stored.isValid) {
        try {
          await ref.read(googleAuthGatewayProvider).clearSession();
        } catch (_) {}
        return;
      }
      if (stored.profile != null) {
        final applied = await _applySession(stored, expectedGen: gen);
        if (!applied || !ref.mounted || gen != _generation) return;
        state = _signedIn(stored);
        _invalidateAccountDependentProviders();
      }
      unawaited(_verifyStoredSession(stored, gen));
    } on Exception {
      // Startup local hydration stays quiet on unexpected storage failures.
    }
  }

  Future<void> _verifyStoredSession(YouTubeSession stored, int gen) async {
    try {
      final repo = await ref.read(catalogRepositoryProvider.future);
      if (!ref.mounted || gen != _generation || _busy) return;
      final verified = await repo.accountProfile(sessionOverride: stored);
      if (!ref.mounted || gen != _generation || _busy) return;

      switch (verified) {
        case Success<GoogleAccountProfile?>(:final value):
          if (value == null) {
            await _clearStaleSession(gen);
            return;
          }
          final updated = stored.copyWith(
            profile: value.copyWith(isBrandAccount: stored.pageId != null),
          );
          if (stored.profile == null || updated != stored) {
            await ref.read(googleAuthGatewayProvider).saveSession(updated);
            if (!ref.mounted || gen != _generation || _busy) return;
            final applied = await _applySession(updated, expectedGen: gen);
            if (!applied || !ref.mounted || gen != _generation || _busy) return;
            state = _signedIn(updated);
            _invalidateAccountDependentProviders();
          }
        case Failure<GoogleAccountProfile?>(:final failure):
          if (failure is AuthRequiredFailure) {
            await _clearStaleSession(gen, error: failure.message);
          } else if (stored.profile == null) {
            await _applySession(null, expectedGen: gen);
          }
      }
    } on Exception {
      // Startup verification stays quiet on unexpected errors.
    }
  }

  Future<void> _clearStaleSession(int gen, {String? error}) async {
    if (!ref.mounted || gen != _generation) return;
    await _applySession(null, expectedGen: gen);
    if (!ref.mounted || gen != _generation) return;
    var combinedError = error;
    try {
      await ref.read(googleAuthGatewayProvider).clearSession();
    } catch (_) {
      combinedError = combinedError == null
          ? 'Could not finish clearing stored YouTube Music session data.'
          : '$combinedError Could not finish clearing stored session data.';
    }
    if (!ref.mounted || gen != _generation) return;
    state = GoogleAuthState(error: combinedError);
    _invalidateAccountDependentProviders();
  }

  Future<bool> signIn({bool isDark = false}) =>
      _authenticate(WebSessionMode.signIn, isDark: isDark);

  Future<bool> switchChannel({bool isDark = false}) =>
      _authenticate(WebSessionMode.switchChannel, isDark: isDark);

  Future<bool> _authenticate(WebSessionMode mode, {bool isDark = false}) async {
    if (_busy) return false;
    _busy = true;
    var previousState = state;
    try {
      state = GoogleAuthState(
        status: GoogleAuthStatus.signingIn,
        profile: previousState.profile,
        isBrandAccount: previousState.isBrandAccount,
        scopeKey: previousState.scopeKey,
      );
      await _localHydration;
      if (!ref.mounted) return false;

      final gen = ++_generation;
      previousState = state.profile != null
          ? GoogleAuthState(
              status: GoogleAuthStatus.signedIn,
              profile: state.profile,
              isBrandAccount: state.isBrandAccount,
              scopeKey: state.scopeKey,
            )
          : previousState;
      final previousSession = _activeSession;
      final restoredState = previousSession?.profile != null
          ? _signedIn(previousSession!)
          : GoogleAuthState(
              status: previousState.profile != null
                  ? GoogleAuthStatus.signedIn
                  : GoogleAuthStatus.signedOut,
              profile: previousState.profile,
              isBrandAccount: previousState.isBrandAccount,
              scopeKey: previousState.scopeKey,
            );
      previousState = restoredState;
      state = GoogleAuthState(
        status: GoogleAuthStatus.signingIn,
        profile: restoredState.profile,
        isBrandAccount: restoredState.isBrandAccount,
        scopeKey: restoredState.scopeKey,
      );

      final captured = await ref
          .read(googleAuthGatewayProvider)
          .openWebLogin(
            mode: mode,
            initialCookie: mode == WebSessionMode.switchChannel
                ? previousSession?.cookie
                : null,
            isDark: isDark,
          );
      if (!ref.mounted || gen != _generation) return false;
      if (captured == null) {
        state = restoredState;
        return false;
      }
      if (!captured.isValid) {
        state = _failureState(
          restoredState,
          'YouTube Music session could not be verified. Please try again.',
        );
        return false;
      }
      final repo = await ref.read(catalogRepositoryProvider.future);
      if (!ref.mounted || gen != _generation) return false;
      final verification = await repo.accountProfile(sessionOverride: captured);
      if (!ref.mounted || gen != _generation) return false;

      switch (verification) {
        case Failure<GoogleAccountProfile?>(:final failure):
          state = _failureState(restoredState, failure.message);
          return false;
        case Success<GoogleAccountProfile?>(:final value):
          if (value == null) {
            state = _failureState(
              restoredState,
              'No signed-in YouTube Music account was found.',
            );
            return false;
          }
          final verified = captured.copyWith(
            profile: value.copyWith(isBrandAccount: captured.pageId != null),
          );
          await ref.read(googleAuthGatewayProvider).saveSession(verified);
          if (!ref.mounted || gen != _generation) return false;
          final applied = await _applySession(verified, expectedGen: gen);
          if (!applied || !ref.mounted || gen != _generation) return false;
          state = _signedIn(verified);
          _invalidateAccountDependentProviders();
          return true;
      }
    } on MeusicFailure catch (failure) {
      if (ref.mounted) state = _failureState(previousState, failure.message);
      return false;
    } catch (_) {
      if (ref.mounted) {
        state = _failureState(
          previousState,
          'Could not sign in to YouTube Music. Please try again.',
        );
      }
      return false;
    } finally {
      _busy = false;
    }
  }

  GoogleAuthState _failureState(GoogleAuthState previous, String message) =>
      GoogleAuthState(
        status: previous.profile != null
            ? GoogleAuthStatus.signedIn
            : GoogleAuthStatus.signedOut,
        profile: previous.profile,
        isBrandAccount: previous.isBrandAccount,
        scopeKey: previous.scopeKey,
        error: message,
      );

  Future<void> signOut() async {
    if (_busy) return;
    _busy = true;
    try {
      await _localHydration;
      if (!ref.mounted) return;
      final gen = ++_generation;
      final applied = await _applySession(null, expectedGen: gen);
      if (!applied || !ref.mounted || gen != _generation) return;
      state = const GoogleAuthState();
      _invalidateAccountDependentProviders();
      try {
        await ref.read(googleAuthGatewayProvider).clearSession();
      } catch (_) {
        if (ref.mounted && gen == _generation) {
          state = const GoogleAuthState(
            error:
                'Meusic cleared your session, but could not finish clearing stored data.',
          );
        }
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> handleAuthExpired({
    String? expectedScopeKey,
    String? message,
  }) async {
    if (_busy || !ref.mounted) return;
    final currentScope = _activeSession?.scopeKey;
    if (currentScope == null) return;
    if (expectedScopeKey != null && expectedScopeKey != currentScope) return;
    _busy = true;
    try {
      final gen = ++_generation;
      await _clearStaleSession(
        gen,
        error:
            message ??
            'Your YouTube Music session expired. Please sign in again.',
      );
    } finally {
      _busy = false;
    }
  }
}

// Account failures need user action, not background retries.
Duration? _youtubeRetry(int retryCount, Object error) => null;

final youtubeAccountPlaylistsProvider = FutureProvider.autoDispose
    .family<BrowsePage, String?>((ref, token) async {
      final auth = ref.watch(googleAuthProvider);
      if (!auth.isSignedIn) return BrowsePage();
      final repo = await ref.watch(catalogRepositoryProvider.future);
      return catalogValue(await repo.libraryPlaylists(continuation: token));
    }, retry: _youtubeRetry);

final youtubeAccountPlaylistProvider = FutureProvider.autoDispose
    .family<PlaylistDetail, PlaylistQuery>((ref, request) async {
      final auth = ref.watch(googleAuthProvider);
      if (!auth.isSignedIn) throw const AuthRequiredFailure();
      final repo = await ref.watch(catalogRepositoryProvider.future);
      return catalogValue(
        await repo.playlist(request.id, continuation: request.continuation),
      );
    }, retry: _youtubeRetry);
