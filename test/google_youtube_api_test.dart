import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meusic/core/constants/innertube_clients.dart'
    show InnerTubeClients, MusicBrowseIds;
import 'package:meusic/core/utils/result.dart';
import 'package:meusic/data/auth/google_auth_service.dart';
import 'package:meusic/data/innertube/innertube_client.dart';
import 'package:meusic/data/innertube/innertube_parser.dart';
import 'package:meusic/data/innertube/json_read.dart';
import 'package:meusic/data/innertube/ytmusic_repository.dart';
import 'package:meusic/data/lyrics/lyrics_providers.dart';
import 'package:meusic/data/models/catalog_models.dart' show BrowsePage;
import 'package:meusic/data/models/track.dart';
import 'package:meusic/data/youtube/youtube_links.dart';
import 'package:meusic/providers/auth_providers.dart';
import 'package:meusic/providers/core_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_google_auth_gateway.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final (int, JsonMap) Function(RequestOptions) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final (status, body) = respond(options);
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

JsonMap _accountMenuPayload({
  String name = 'Test Listener',
  String? email = 'listener@example.com',
  String? handle,
}) => {
  'actions': [
    {
      'openPopupAction': {
        'popup': {
          'multiPageMenuRenderer': {
            'header': {
              'activeAccountHeaderRenderer': {
                'accountName': {
                  'runs': [
                    {'text': name},
                  ],
                },
                if (email != null)
                  'email': {
                    'runs': [
                      {'text': email},
                    ],
                  },
                if (handle != null)
                  'channelHandle': {
                    'runs': [
                      {'text': handle},
                    ],
                  },
                'accountPhoto': {
                  'thumbnails': [
                    {'url': 'https://example.com/small.jpg'},
                    {'url': 'https://example.com/avatar.jpg'},
                  ],
                },
              },
            },
          },
        },
      },
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('normalizeDataSyncId extracts delegated segment like BitChord', () {
    expect(normalizeDataSyncId(null), isNull);
    expect(normalizeDataSyncId('   '), isNull);
    expect(normalizeDataSyncId('plain-id'), 'plain-id');
    expect(normalizeDataSyncId('acct||delegated'), 'delegated');
    expect(normalizeDataSyncId('acct||'), 'acct');
    expect(normalizeDataSyncId('||delegated'), 'delegated');
    expect(normalizeDataSyncId('  a  ||  b  '), 'b');
    expect(normalizeDataSyncId('||'), isNull);
  });

  test('extractSapisid and hasValidApiSid match exact cookie names only', () {
    expect(extractSapisid('SID=1; SAPISID=s1; __Secure-3PAPISID=s3'), 's1');
    expect(
      extractSapisid('__Secure-1PAPISID=s1p; __Secure-3PAPISID=s3'),
      's3',
    );
    expect(extractSapisid('__Secure-1PAPISID=s1p'), 's1p');
    expect(extractSapisid('MY_SAPISID=fake; SAPISID_COPY=fake'), isNull);
    expect(extractSapisid('SAPISID=; SID=1'), isNull);
    expect(hasValidApiSid('MY_SAPISID=fake'), isFalse);
    expect(hasValidApiSid('__Secure-3PAPISID=valid_val'), isTrue);
  });

  test('buildSapisidHash matches Google SHA-1 SAPISIDHASH format', () {
    const ts = 1700000000;
    const sapisid = 'test_sapisid_secret';
    final expectedDigest = sha1.convert(
      utf8.encode('$ts $sapisid https://music.youtube.com'),
    );
    expect(
      buildSapisidHash(sapisid, timestampSeconds: ts),
      'SAPISIDHASH ${ts}_$expectedDigest',
    );
  });

  test('YouTubeSession normalizes fields and redacts secrets in toString/scopeKey', () {
    final parsed = YouTubeSession.fromRawMap({
      'cookie': 'SID=abc; __Secure-3PAPISID=sec_3p',
      'dataSyncId': 'primary||delegated_id',
      'authUser': '',
      'visitorData': 'CgtVis',
      'clientVersion': '1.20260707.12.00',
    });
    expect(parsed, isNotNull);
    expect(parsed!.dataSyncId, 'delegated_id');
    expect(parsed.authUser, '0');
    expect(parsed.toString(), isNot(contains('sec_3p')));
    expect(parsed.toString(), isNot(contains('SID=abc')));
    expect(parsed.scopeKey, isNot(contains('sec_3p')));

    final brand = YouTubeSession.fromRawMap({
      'cookie': 'SID=abc; SAPISID=sec_1',
      'pageId': '10999',
      'dataSyncId': 'primary||ignored',
    });
    expect(brand!.dataSyncId, '10999');
    expect(brand.isBrandAccount, isTrue);
    expect(brand.scopeKey, isNot(parsed.scopeKey));

    expect(
      YouTubeSession.fromRawMap({'cookie': 'SID=only'}),
      isNull,
    );
  });

  test('playlist IDs only come from recognized links or raw playlist IDs', () {
    const links = {
      ' https://music.youtube.com/playlist?list=PL_fixture-1 ': 'PL_fixture-1',
      'https://www.youtube.com/playlist?list=OLAKexample': 'OLAKexample',
      'https://youtu.be/video?si=a&list=PLexample': 'PLexample',
      'PLexample': 'PLexample',
      'OLAKexample': 'OLAKexample',
      'RDCLAKexample': 'RDCLAKexample',
      'VLPLexample': 'VLPLexample',
      'LL': 'LL',
      'VLLM': 'VLLM',
    };
    for (final entry in links.entries) {
      expect(extractYouTubePlaylistId(entry.key), entry.value);
    }
    for (final invalid in [
      '',
      'random words',
      'PL',
      'PL/slash',
      'LLother',
      'https://youtube.com.evil.example/playlist?list=PLexample',
      'https://www.youtube.com@evil.example/?list=PLexample',
      'https://www.youtube.com/watch?v=abc',
      'https://www.youtube.com/?list=PL1&list=PL2',
      'https://www.youtube.com/?list=PL%0A',
      'https://www.youtube.com/?list=%FF',
      'file://www.youtube.com/?list=PLexample',
    ]) {
      expect(extractYouTubePlaylistId(invalid), isNull, reason: invalid);
    }
  });

  group('Authenticated InnerTubeClient & YtMusicRepository', () {
    late Dio dio;
    late SharedPreferences prefs;
    late InnerTubeClient client;
    late YtMusicRepository repo;
    late _Adapter adapter;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'innertube.visitorData': 'anon-visitor',
      });
      prefs = await SharedPreferences.getInstance();
      dio = Dio();
      adapter = _Adapter((req) {
        if (req.uri.path.endsWith('/account/account_menu')) {
          return (200, _accountMenuPayload());
        }
        return (200, {'contents': []});
      });
      dio.httpClientAdapter = adapter;
      client = InnerTubeClient(dio, prefs);
      repo = YtMusicRepository(client);
    });

    tearDown(() => dio.close(force: true));

    test('signs WEB_REMIX requests and strips auth on anonymous/native profiles', () async {
      client.setSession(youtubeBrandCapturedSession);

      await client.browse('FEmusic_home');
      final authed = adapter.requests.single;
      expect(authed.headers['Cookie'], youtubeCookie);
      expect(authed.headers['Authorization'], startsWith('SAPISIDHASH '));
      expect(authed.headers['X-Goog-AuthUser'], '0');
      expect(authed.headers['X-Goog-PageId'], '10999888777');
      expect(authed.headers['X-Goog-Visitor-Id'], 'CgtVisitorFixture');
      expect(authed.headers['X-YouTube-Client-Version'], '1.20260707.12.00');
      expect(authed.followRedirects, isFalse);
      expect(
        object(field(authed.data, 'user'))['onBehalfOfUser'],
        '10999888777',
      );
      expect(prefs.getString('innertube.visitorData'), 'anon-visitor');

      adapter.requests.clear();
      await client.suggestions('lofi');
      await client.lyricsBrowse('MPLYt_123');
      await client.player('vid1', profile: InnerTubeClients.visionOs);
      await client.player('vid1', profile: InnerTubeClients.androidVr);

      for (final req in adapter.requests) {
        expect(req.headers.containsKey('Cookie'), isFalse, reason: req.uri.path);
        expect(req.headers.containsKey('Authorization'), isFalse);
        expect(req.headers.containsKey('X-Goog-AuthUser'), isFalse);
        expect(req.headers.containsKey('X-Goog-PageId'), isFalse);
        expect(object(field(req.data, 'user'))['onBehalfOfUser'], isNull);
        expect(req.followRedirects, isTrue);
      }
    });

    test('parses accountProfile with channelHandle fallback and isolates cache per session', () async {
      const parser = InnerTubeParser();
      final brand = parser.accountProfile(
        _accountMenuPayload(name: 'Studio', email: null, handle: '@studio'),
        fallbackId: '1099',
        isBrandAccount: true,
      );
      expect(brand?.displayName, 'Studio');
      expect(brand?.email, '@studio');
      expect(brand?.id, '1099');
      expect(brand?.photoUrl, 'https://example.com/avatar.jpg');
      expect(brand?.isBrandAccount, isTrue);
      expect(parser.accountProfile({'actions': []}), isNull);

      await repo.browse('FEmusic_home');
      expect(adapter.requests, hasLength(1));

      client.setSession(youtubeCapturedSession);
      await repo.browse('FEmusic_home');
      expect(adapter.requests, hasLength(2));

      client.setSession(youtubeBrandCapturedSession);
      await repo.browse('FEmusic_home');
      expect(adapter.requests, hasLength(3));
    });

    test('maps HTTP 401 to AuthRequiredFailure and LL/LM playlists to VLLM', () async {
      final res401 = Dio()
        ..httpClientAdapter = _Adapter((_) => (401, {'error': {}}));
      addTearDown(() => res401.close(force: true));
      final failingRepo = YtMusicRepository(InnerTubeClient(res401, prefs));
      final profileResult = await failingRepo.accountProfile();
      expect((profileResult as Failure<GoogleAccountProfile?>).failure, isA<AuthRequiredFailure>());

      await repo.playlist('LL');
      expect(object(adapter.requests.single.data)['browseId'], 'VLLM');
    });

    test('YouTubeMusicLyricsProvider sends zero auth on next, mobile browse, and web fallback', () async {
      var failMobile = false;
      final lyricsDio = Dio();
      addTearDown(() => lyricsDio.close(force: true));
      final lyricsAdapter = _Adapter((req) {
        if (req.uri.path.endsWith('/next')) {
          return (
            200,
            {
              'contents': {
                'singleColumnMusicWatchNextResultsRenderer': {
                  'tabbedRenderer': {
                    'watchNextTabbedResultsRenderer': {
                      'tabs': [
                        {
                          'tabRenderer': {
                            'endpoint': {
                              'browseEndpoint': {'browseId': 'MPLYt_123'},
                            },
                          },
                        },
                      ],
                    },
                  },
                },
              },
            },
          );
        }
        final clientName = object(field(req.data, 'client'))['clientName'];
        if (clientName == 'ANDROID_MUSIC') {
          if (failMobile) return (500, {'error': {}});
          return (
            200,
            {
              'contents': {
                'timedLyricsModel': {
                  'timedLyricsData': [
                    {
                      'lyricLine': 'Anon lyric',
                      'cueRange': {
                        'startTimeMilliseconds': 1000,
                        'endTimeMilliseconds': 2000,
                      },
                    },
                  ],
                },
              },
            },
          );
        }
        return (
          200,
          {
            'contents': {
              'musicDescriptionShelfRenderer': {
                'description': {
                  'runs': [
                    {'text': 'Fallback web lyric'},
                  ],
                },
              },
            },
          },
        );
      });
      lyricsDio.httpClientAdapter = lyricsAdapter;
      final signedClient = InnerTubeClient(lyricsDio, prefs)
        ..setSession(youtubeBrandCapturedSession);
      final provider = YouTubeMusicLyricsProvider(signedClient);
      final track = Track(
        id: 'vid-lyrics',
        source: TrackSource.ytMusic,
        title: 'Track',
      );

      final timed = await provider.fetch(track);
      expect(timed.lines.single.text, 'Anon lyric');

      failMobile = true;
      final fallback = await provider.fetch(track);
      expect(fallback.lines.single.text, 'Fallback web lyric');

      expect(lyricsAdapter.requests, hasLength(5));
      for (final req in lyricsAdapter.requests) {
        expect(req.headers.containsKey('Cookie'), isFalse);
        expect(req.headers.containsKey('Authorization'), isFalse);
        expect(req.headers.containsKey('X-Goog-AuthUser'), isFalse);
        expect(req.headers.containsKey('X-Goog-PageId'), isFalse);
        expect(object(field(req.data, 'user'))['onBehalfOfUser'], isNull);
      }

      lyricsAdapter.requests.clear();
      await signedClient.next('vid-lyrics', playlistId: 'RDAMVMvid-lyrics');
      expect(lyricsAdapter.requests.single.headers['Cookie'], youtubeCookie);
      expect(
        lyricsAdapter.requests.single.headers['Authorization'],
        startsWith('SAPISIDHASH '),
      );
    });
  });

  group('GoogleAuthController', () {
    (_Adapter, Dio) mockHttp({int accountMenuStatus = 200, JsonMap? menu}) {
      final adapter = _Adapter((req) {
        if (req.uri.path.endsWith('/account/account_menu')) {
          return (accountMenuStatus, menu ?? _accountMenuPayload());
        }
        if (object(req.data)['browseId'] == MusicBrowseIds.likedPlaylists) {
          return (
            200,
            {
              'contents': {
                'singleColumnBrowseResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'content': {
                          'sectionListRenderer': {
                            'contents': [
                              {
                                'gridRenderer': {
                                  'items': [
                                    {
                                      'musicTwoRowItemRenderer': {
                                        'title': {
                                          'runs': [
                                            {'text': 'My Focus Mix'},
                                          ],
                                        },
                                        'navigationEndpoint': {
                                          'browseEndpoint': {
                                            'browseId': 'VLPL_focus',
                                          },
                                        },
                                      },
                                    },
                                  ],
                                },
                              },
                            ],
                          },
                        },
                      },
                    },
                  ],
                },
              },
            },
          );
        }
        if (object(req.data)['browseId'] == 'VLLM') {
          return (
            200,
            {
              'header': {
                'musicDetailHeaderRenderer': {
                  'title': {
                    'runs': [
                      {'text': 'Liked Music'},
                    ],
                  },
                },
              },
              'contents': {},
            },
          );
        }
        return (200, {'contents': []});
      });
      final dio = Dio()..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      return (adapter, dio);
    }

    ProviderContainer setup(FakeGoogleAuthGateway gateway, Dio dio) {
      SharedPreferences.setMockInitialValues({
        'innertube.visitorData': 'anon-visitor',
      });
      return ProviderContainer.test(
        overrides: [
          googleAuthGatewayProvider.overrideWithValue(gateway),
          httpProvider.overrideWithValue(dio),
        ],
      );
    }

    test('hydrates stored session and applies credentials to InnerTubeClient', () async {
      final (adapter, dio) = mockHttp();
      final gateway = FakeGoogleAuthGateway(stored: youtubeStoredSession);
      final container = setup(gateway, dio);
      final signedIn = Completer<GoogleAuthState>();
      container.listen(googleAuthProvider, (_, next) {
        if (next.isSignedIn && !signedIn.isCompleted) signedIn.complete(next);
      });

      final auth = await signedIn.future;
      expect(gateway.loadCalls, 1);
      expect(auth.profile, googleProfile);
      expect((await container.read(innerTubeProvider.future)).isSignedIn, isTrue);
      final playlists = await container.read(youtubeAccountPlaylistsProvider(null).future);
      expect(playlists.shelves.single.items.single.browseId, 'VLPL_focus');
      expect(
        adapter.requests.any((r) => r.headers['Authorization']?.toString().startsWith('SAPISIDHASH ') == true),
        isTrue,
      );
    });

    test('clears stored session when startup verification returns 401', () async {
      final (_, dio) = mockHttp(accountMenuStatus: 401, menu: {});
      final gateway = FakeGoogleAuthGateway(stored: youtubeStoredSession);
      final container = setup(gateway, dio);
      final cleared = Completer<GoogleAuthState>();
      var sawSignedIn = false;
      container.listen(googleAuthProvider, (_, next) {
        if (next.isSignedIn) sawSignedIn = true;
        if (sawSignedIn && !next.isSignedIn && next.error != null && !cleared.isCompleted) {
          cleared.complete(next);
        }
      });

      final state = await cleared.future;
      expect(gateway.clearCalls, 1);
      expect(state.error, contains('expired'));
      expect((await container.read(innerTubeProvider.future)).isSignedIn, isFalse);
    });

    test('keeps stored session when startup verification fails offline', () async {
      final offlineAttempted = Completer<void>();
      final offlineDio = Dio()
        ..httpClientAdapter = _Adapter((_) {
          if (!offlineAttempted.isCompleted) offlineAttempted.complete();
          throw const SocketException('offline');
        });
      addTearDown(() => offlineDio.close(force: true));
      final gateway = FakeGoogleAuthGateway(stored: youtubeStoredSession);
      final container = setup(gateway, offlineDio);
      final signedIn = Completer<GoogleAuthState>();
      container.listen(googleAuthProvider, (_, next) {
        if (next.isSignedIn && !signedIn.isCompleted) signedIn.complete(next);
      });

      await signedIn.future;
      await offlineAttempted.future;
      await pumpEventQueue();
      expect(container.read(googleAuthProvider).isSignedIn, isTrue);
      expect(gateway.clearCalls, 0);
    });

    test('verifies account_menu before saving sign-in and supports Switch Channel', () async {
      final (_, dio) = mockHttp(
        menu: _accountMenuPayload(name: 'Test Listener', email: 'listener@example.com'),
      );
      final gateway = FakeGoogleAuthGateway();
      final container = setup(gateway, dio);
      final controller = container.read(googleAuthProvider.notifier);

      expect(await controller.signIn(), isTrue);
      expect(gateway.loginRequests.single.mode, WebSessionMode.signIn);
      expect(gateway.savedSessions, hasLength(1));
      expect(container.read(googleAuthProvider).profile?.displayName, 'Test Listener');
      expect(container.read(googleAuthProvider).isBrandAccount, isFalse);

      expect(await controller.switchChannel(), isTrue);
      expect(gateway.loginRequests.last.mode, WebSessionMode.switchChannel);
      expect(gateway.loginRequests.last.initialCookie, youtubeCookie);
      expect(container.read(googleAuthProvider).isBrandAccount, isTrue);
    });

    test('rejects unverified account_menu capture and handles canceled sign-in', () async {
      final (_, emptyMenuDio) = mockHttp(menu: {'actions': []});
      final gateway = FakeGoogleAuthGateway();
      final container = setup(gateway, emptyMenuDio);
      expect(await container.read(googleAuthProvider.notifier).signIn(), isFalse);
      expect(gateway.savedSessions, isEmpty);
      expect(container.read(googleAuthProvider).isSignedIn, isFalse);
      expect(container.read(googleAuthProvider).error, contains('No signed-in'));

      final (_, okDio) = mockHttp();
      final canceledGateway = FakeGoogleAuthGateway(loginResult: null);
      final canceledContainer = setup(canceledGateway, okDio);
      expect(await canceledContainer.read(googleAuthProvider.notifier).signIn(), isFalse);
      expect(canceledContainer.read(googleAuthProvider).error, isNull);
    });

    test('signOut clears credentials and blocks account playlist reads', () async {
      final (adapter, dio) = mockHttp();
      final gateway = FakeGoogleAuthGateway(stored: youtubeStoredSession);
      final container = setup(gateway, dio);
      final playlists = youtubeAccountPlaylistsProvider(null);
      final detail = youtubeAccountPlaylistProvider((id: 'VLLM', continuation: null));
      final pSub = container.listen(playlists, (_, _) {});
      final dSub = container.listen(detail, (_, _) {});
      final signedIn = Completer<void>();
      container.listen(googleAuthProvider, (_, next) {
        if (next.isSignedIn && !signedIn.isCompleted) signedIn.complete();
      });

      await signedIn.future;
      await pumpEventQueue();
      expect((await container.read(playlists.future)).shelves, hasLength(1));
      expect((await container.read(detail.future)).title, 'Liked Music');

      final countBefore = adapter.requests.length;
      await container.read(googleAuthProvider.notifier).signOut();
      expect(gateway.clearCalls, 1);
      expect(container.read(googleAuthProvider).isSignedIn, isFalse);
      expect((await container.read(playlists.future)).shelves, isEmpty);
      await expectLater(
        container.read(detail.future),
        throwsA(isA<AuthRequiredFailure>()),
      );
      expect(pSub.read().value!.shelves, isEmpty);
      expect(dSub.read().error, isA<AuthRequiredFailure>());
      expect(adapter.requests.length, countBefore);
    });

    test('runtime 401 clears matching active session and ignores stale scope', () async {
      var homeStatus = 200;
      final runtimeAdapter = _Adapter((req) {
        if (req.uri.path.endsWith('/account/account_menu')) {
          return (200, _accountMenuPayload());
        }
        return (homeStatus, {'contents': []});
      });
      final dio = Dio()..httpClientAdapter = runtimeAdapter;
      addTearDown(() => dio.close(force: true));
      final gateway = FakeGoogleAuthGateway();
      final container = setup(gateway, dio);
      final controller = container.read(googleAuthProvider.notifier);

      expect(await controller.signIn(), isTrue);
      final scopeA = container.read(googleAuthProvider).scopeKey;
      expect(await controller.switchChannel(), isTrue);
      final scopeB = container.read(googleAuthProvider).scopeKey;
      expect(scopeB, isNot(scopeA));

      // Delayed 401 from old session A must not clear active session B.
      await controller.handleAuthExpired(expectedScopeKey: scopeA);
      expect(container.read(googleAuthProvider).isSignedIn, isTrue);
      expect(container.read(googleAuthProvider).scopeKey, scopeB);

      // Runtime 401 for active session B triggers automatic expiry & cleanup.
      homeStatus = 401;
      final repo = await container.read(catalogRepositoryProvider.future);
      final result = await repo.home();
      expect((result as Failure<BrowsePage>).failure, isA<AuthRequiredFailure>());
      await pumpEventQueue();
      expect(container.read(googleAuthProvider).isSignedIn, isFalse);
      expect(container.read(googleAuthProvider).error, contains('expired'));
      expect((await container.read(innerTubeProvider.future)).isSignedIn, isFalse);
      expect(gateway.clearCalls, 1);
    });

    test('interactive sign-in waits for delayed local hydration before cancel restore', () async {
      final (_, dio) = mockHttp();
      final loadGate = Completer<void>();
      final gateway = FakeGoogleAuthGateway(
        stored: youtubeStoredSession,
        loginResult: null,
        loadDelay: loadGate.future,
      );
      final container = setup(gateway, dio);
      final controller = container.read(googleAuthProvider.notifier);

      final signInFuture = controller.signIn();
      await pumpEventQueue();
      loadGate.complete();
      expect(await signInFuture, isFalse);

      final auth = container.read(googleAuthProvider);
      expect(auth.isSignedIn, isTrue);
      expect(auth.profile, googleProfile);
      expect((await container.read(innerTubeProvider.future)).isSignedIn, isTrue);
    });

    test('signOut clears runtime session even if persistent store clear throws', () async {
      final (_, dio) = mockHttp();
      final gateway = FakeGoogleAuthGateway(
        stored: youtubeStoredSession,
        clearError: const FileSystemException('commit failed'),
      );
      final container = setup(gateway, dio);
      final signedIn = Completer<void>();
      container.listen(googleAuthProvider, (_, next) {
        if (next.isSignedIn && !signedIn.isCompleted) signedIn.complete();
      });
      await signedIn.future;
      await pumpEventQueue();

      await container.read(googleAuthProvider.notifier).signOut();
      final auth = container.read(googleAuthProvider);
      expect(auth.isSignedIn, isFalse);
      expect(auth.error, contains('could not finish clearing stored data'));
      expect((await container.read(innerTubeProvider.future)).isSignedIn, isFalse);
    });
  });
}
