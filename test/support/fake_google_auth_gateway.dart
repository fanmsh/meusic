import 'package:meusic/core/utils/result.dart';
import 'package:meusic/data/auth/google_auth_service.dart';

const googleClientId = '12345-fixture.apps.googleusercontent.com';
const googleProfile = GoogleAccountProfile(
  id: 'google-user',
  email: 'listener@example.com',
  displayName: 'Test Listener',
);
const googleSession = (profile: googleProfile, hasYoutubeScope: true);

class FakeGoogleAuthGateway implements GoogleAuthGateway {
  FakeGoogleAuthGateway({this.silent, this.interactive = googleSession});

  final GoogleAuthSession? silent, interactive;
  GoogleAuthSession? _current;
  String? silentClientId, signInClientId;
  final tokenRequests = <bool>[];
  int signOutCalls = 0;

  @override
  Future<GoogleAuthSession?> attemptSilentSignIn({
    required String serverClientId,
  }) async {
    silentClientId = serverClientId;
    return _current = silent;
  }

  @override
  Future<GoogleAuthSession?> signIn({required String serverClientId}) async {
    if (serverClientId.trim().isEmpty) {
      throw const GoogleSignInConfigFailure(
        'Configure a Google Web Client ID.',
      );
    }
    signInClientId = serverClientId;
    return _current = interactive;
  }

  @override
  Future<String?> getAccessToken({bool interactive = false}) async {
    tokenRequests.add(interactive);
    return _current?.hasYoutubeScope == true ? 'fixture-token' : null;
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
    _current = null;
  }
}
