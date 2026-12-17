import 'package:google_sign_in/google_sign_in.dart';

import '../../core/utils/result.dart';

const youtubeReadonlyScope = 'https://www.googleapis.com/auth/youtube.readonly';
const youtubeAuthScopes = <String>[youtubeReadonlyScope];

final class GoogleAccountProfile {
  const GoogleAccountProfile({
    required this.id,
    required this.email,
    this.displayName,
    this.photoUrl,
  });

  final String id, email;
  final String? displayName, photoUrl;
}

enum GoogleAuthStatus { signedOut, signingIn, signedIn }

typedef GoogleAuthSession = ({
  GoogleAccountProfile profile,
  bool hasYoutubeScope,
});

abstract interface class GoogleAuthGateway {
  Future<GoogleAuthSession?> attemptSilentSignIn({
    required String serverClientId,
  });
  Future<GoogleAuthSession?> signIn({required String serverClientId});
  Future<String?> getAccessToken({bool interactive = false});
  Future<void> signOut();
}

final class PluginGoogleAuthGateway implements GoogleAuthGateway {
  static String? _initializedServerClientId;
  static Future<void>? _initialization;
  GoogleSignInAccount? _account;

  GoogleSignIn get _plugin => GoogleSignIn.instance;

  Future<void> _initialize(String clientId) async {
    final id = clientId.trim();
    if (id.isEmpty) {
      throw const GoogleSignInConfigFailure(
        'Configure a Google OAuth Web Client ID in Settings > Account '
        '(or build with --dart-define=GOOGLE_SERVER_CLIENT_ID=...) to sign in with Google.',
      );
    }
    if (_initializedServerClientId != null &&
        _initializedServerClientId != id) {
      throw const GoogleSignInConfigFailure(
        'Restart Meusic to apply the updated Google Web Client ID.',
      );
    }
    _initializedServerClientId = id;
    await (_initialization ??= _plugin.initialize(serverClientId: id));
  }

  GoogleAuthSession _session(GoogleSignInAccount account, bool authorized) {
    _account = account;
    return (
      profile: GoogleAccountProfile(
        id: account.id,
        email: account.email,
        displayName: account.displayName,
        photoUrl: account.photoUrl,
      ),
      hasYoutubeScope: authorized,
    );
  }

  @override
  Future<GoogleAuthSession?> attemptSilentSignIn({
    required String serverClientId,
  }) async {
    if (serverClientId.trim().isEmpty) return null;
    await _initialize(serverClientId);
    final pending = _plugin.attemptLightweightAuthentication();
    final account = pending == null ? null : await pending;
    if (account == null) return null;
    final authorization = await account.authorizationClient
        .authorizationForScopes(youtubeAuthScopes);
    return _session(account, authorization != null);
  }

  @override
  Future<GoogleAuthSession?> signIn({required String serverClientId}) async {
    try {
      await _initialize(serverClientId);
      final account = await _plugin.authenticate(scopeHint: youtubeAuthScopes);
      final client = account.authorizationClient;
      final authorization =
          await client.authorizationForScopes(youtubeAuthScopes) ??
          await client.authorizeScopes(youtubeAuthScopes);
      return _session(account, authorization.accessToken.isNotEmpty);
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled) {
        _account = null;
        return null;
      }
      // 7.2.0 has no developerError enum member. Also accept that code if
      // exposed by a later platform interface.
      if (const {
        'clientConfigurationError',
        'providerConfigurationError',
        'developerError',
      }.contains(error.code.name)) {
        throw const GoogleSignInConfigFailure(
          'Check the Android OAuth client for com.meusic.app and its signing '
          'SHA-1, and the Google Web Client ID in Settings > Account.',
        );
      }
      rethrow;
    }
  }

  @override
  Future<String?> getAccessToken({bool interactive = false}) async {
    final client = _account?.authorizationClient;
    if (client == null) return null;
    try {
      final authorization = await client.authorizationForScopes(
        youtubeAuthScopes,
      );
      return authorization?.accessToken ??
          (interactive
              ? (await client.authorizeScopes(youtubeAuthScopes)).accessToken
              : null);
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled ||
          error.code == GoogleSignInExceptionCode.userMismatch) {
        return null;
      }
      rethrow;
    }
  }

  @override
  Future<void> signOut() async {
    _account = null;
    if (_initialization != null) {
      await _initialization;
      await _plugin.signOut();
    }
  }
}
