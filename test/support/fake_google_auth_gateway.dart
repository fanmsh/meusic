import 'package:meusic/data/auth/google_auth_service.dart';

const youtubeCookie = 'SID=fixture_sid; SAPISID=fixture_sapisid';

const googleProfile = GoogleAccountProfile(
  id: 'CgtFeGFtcGxl||1042',
  email: 'listener@example.com',
  displayName: 'Test Listener',
  photoUrl: 'https://example.com/avatar.jpg',
);

const googleBrandProfile = GoogleAccountProfile(
  id: '10999888777',
  email: '@brandchannel',
  displayName: 'Brand Channel',
  photoUrl: 'https://example.com/brand.jpg',
  isBrandAccount: true,
);

const youtubeCapturedSession = YouTubeSession(
  cookie: youtubeCookie,
  dataSyncId: 'CgtFeGFtcGxl||1042',
  authUser: '0',
  visitorData: 'CgtVisitorFixture',
  clientVersion: '1.20260707.12.00',
);

const youtubeBrandCapturedSession = YouTubeSession(
  cookie: youtubeCookie,
  pageId: '10999888777',
  dataSyncId: '10999888777',
  authUser: '0',
  visitorData: 'CgtVisitorFixture',
  clientVersion: '1.20260707.12.00',
);

const youtubeStoredSession = YouTubeSession(
  cookie: youtubeCookie,
  dataSyncId: 'CgtFeGFtcGxl||1042',
  authUser: '0',
  visitorData: 'CgtVisitorFixture',
  clientVersion: '1.20260707.12.00',
  profile: googleProfile,
);

class FakeGoogleAuthGateway implements GoogleAuthGateway {
  FakeGoogleAuthGateway({
    this.stored,
    this.loginResult = youtubeCapturedSession,
    this.switchResult = youtubeBrandCapturedSession,
    this.loadDelay,
    this.clearError,
  });

  YouTubeSession? stored;
  final YouTubeSession? loginResult;
  final YouTubeSession? switchResult;
  final Future<void>? loadDelay;
  final Object? clearError;

  int loadCalls = 0;
  int clearCalls = 0;
  final savedSessions = <YouTubeSession>[];
  final loginRequests = <({WebSessionMode mode, String? initialCookie})>[];

  @override
  Future<YouTubeSession?> loadStoredSession() async {
    loadCalls++;
    if (loadDelay != null) await loadDelay;
    return stored;
  }

  @override
  Future<void> saveSession(YouTubeSession session) async {
    savedSessions.add(session);
    stored = session;
  }

  @override
  Future<void> clearSession() async {
    clearCalls++;
    if (clearError != null) throw clearError!;
    stored = null;
  }

  @override
  Future<YouTubeSession?> openWebLogin({
    required WebSessionMode mode,
    String? initialCookie,
    bool isDark = false,
  }) async {
    loginRequests.add((mode: mode, initialCookie: initialCookie));
    return switch (mode) {
      WebSessionMode.signIn => loginResult,
      WebSessionMode.switchChannel => switchResult,
    };
  }
}
