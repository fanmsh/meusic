import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meusic/core/utils/result.dart';
import 'package:meusic/data/auth/google_auth_service.dart';
import 'package:meusic/data/models/catalog_models.dart';
import 'package:meusic/data/models/settings_models.dart';
import 'package:meusic/data/models/track.dart';
import 'package:meusic/data/youtube/youtube_data_api.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('settings read trimmed client IDs and fall back for missing or blank values', () {
    final json = {'googleServerClientId': '  $googleClientId  '};
    final settings = MeusicSettings.fromJson(json);
    expect(settings.googleServerClientId, googleClientId);
    expect(settings.toJson()['googleServerClientId'], googleClientId);
    expect(
      settings.copyWith(googleServerClientId: 'changed').googleServerClientId,
      'changed',
    );
    for (final invalid in [null, '', '  ', 123]) {
      expect(
        MeusicSettings.fromJson({'googleServerClientId': invalid})
            .googleServerClientId,
        MeusicSettings.defaultGoogleServerClientId,
      );
    }
  });

  test('YouTube durations parse into milliseconds', () {
    const durations = {
      'PT3M45S': 225000,
      'PT1H2M3S': 3723000,
      'PT58S': 58000,
      'PT4M': 240000,
      'PT0S': 0,
      'P1DT2H': 93600000,
      'PT1.125S': 1125,
    };
    for (final entry in durations.entries) {
      expect(parseIso8601DurationMs(entry.key), entry.value, reason: entry.key);
    }
    for (final invalid in [
      null,
      '',
      'P',
      'PT',
      'P1DT',
      'PT-1S',
      '3:45',
      'PT1M2H',
      'PT1S\n',
      'PT999999999999999999999S',
    ]) {
      expect(parseIso8601DurationMs(invalid), isNull, reason: invalid);
    }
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

  group('YouTube Data API', () {
    late Dio dio;
    late YouTubeDataApi api;
    setUp(() {
      dio = Dio();
      api = YouTubeDataApi(dio);
    });
    tearDown(() => dio.close(force: true));

    test(
      'lists the authenticated user’s playlists and carries the next cursor',
      () async {
        final adapter = _Adapter(
          (request) => (
            200,
            {
              'nextPageToken': 'after',
              'items': [
                {
                  'id': 'PL_fixture',
                  'snippet': {
                    'title': 'Mix',
                    'thumbnails': {
                      'maxres': {'url': 'https://example.com/max'},
                      'high': {'url': 'https://example.com/high'},
                    },
                  },
                  'contentDetails': {'itemCount': 42},
                },
              ],
            },
          ),
        );
        dio.httpClientAdapter = adapter;
        final page = (await api.fetchMyPlaylists(
          accessToken: 'fixture-token',
          pageToken: 'before',
        ) as Success<BrowsePage>).value;
        final request = adapter.requests.single;
        expect(request.uri.origin, 'https://www.googleapis.com');
        expect(request.uri.path, '/youtube/v3/playlists');
        expect(request.uri.queryParameters, {
          'part': 'snippet,contentDetails',
          'mine': 'true',
          'maxResults': '50',
          'pageToken': 'before',
        });
        expect(request.method, 'GET');
        expect(request.headers['Authorization'], 'Bearer fixture-token');
        expect(request.followRedirects, isFalse);
        expect(page.continuationToken, 'after');
        expect(page.shelves.single.title, 'YouTube Playlists');
        final item = page.shelves.single.items.single;
        expect(item.kind, CatalogItemKind.playlist);
        expect(item.id, 'PL_fixture');
        expect(item.browseId, item.id);
        expect(item.playlistId, item.id);
        expect(item.title, 'Mix');
        expect(item.subtitle, '42 tracks');
        expect(item.artworkUrl, 'https://example.com/max');
      },
    );

    test(
      'loads playlist metadata once, filters tombstones and follows pagination',
      () async {
        final adapter = _Adapter((request) {
          if (request.uri.path.endsWith('/playlists')) {
            expect(request.uri.queryParameters, {
              'part': 'snippet,contentDetails',
              'id': 'PL_fixture',
            });
            return (
              200,
              {
                'items': [
                  {
                    'snippet': {'title': 'My Mix', 'description': 'Notes'},
                  },
                ],
              },
            );
          }
          final next = request.uri.queryParameters['pageToken'];
          expect(request.uri.path, '/youtube/v3/playlistItems');
          expect(request.uri.queryParameters['playlistId'], 'PL_fixture');
          expect(request.uri.queryParameters['maxResults'], '50');
          return (
            200,
            {
              if (next == null) 'nextPageToken': 'next',
              'items': [
                {
                  'id': 'not-a-video-id',
                  'snippet': {
                    'title': next == null ? 'Track one' : 'Track two',
                    'videoOwnerChannelTitle': 'Original channel',
                    'channelTitle': 'Playlist owner',
                    'thumbnails': {
                      'default': {'url': 'https://example.com/track'},
                    },
                  },
                  'contentDetails': {
                    'videoId': next == null ? 'video-1' : 'video-2',
                  },
                },
                for (final title in ['Deleted video', 'Private video'])
                  {
                    'snippet': {'title': title},
                    'contentDetails': {'videoId': 'unavailable'},
                  },
                {
                  'id': 'not-a-video-id-either',
                  'snippet': {'title': 'Missing video ID'},
                },
              ],
            },
          );
        });
        dio.httpClientAdapter = adapter;
        Future<PlaylistDetail> fetch([String? token]) async =>
            (await api.fetchPlaylistDetail(
              accessToken: 'fixture-token',
              playlistId: 'PL_fixture',
              pageToken: token,
            ) as Success<PlaylistDetail>).value;
        final first = await fetch();
        expect(first.title, 'My Mix');
        expect(first.description, 'Notes');
        expect(first.artworkUrl, 'https://example.com/track');
        expect(first.continuationToken, 'next');
        expect(first.tracks.single.id, 'video-1');
        expect(first.tracks.single.source, TrackSource.ytMusic);
        expect(first.tracks.single.artists.single.name, 'Original channel');
        final next = await fetch(first.continuationToken);
        expect(next.continuationToken, isNull);
        expect(next.tracks.single.id, 'video-2');
        expect(adapter.requests, hasLength(3));
      },
    );

    test(
      'an empty metadata response does not prevent loading tracks',
      () async {
        dio.httpClientAdapter = _Adapter((request) => (200, {'items': []}));
        final result = await api.fetchPlaylistDetail(
          accessToken: 'fixture-token',
          playlistId: 'PL_fixture',
        );
        expect(
          (result as Success<PlaylistDetail>).value.title,
          'YouTube Playlist',
        );
      },
    );

    test(
      'LL fetches liked videos with duration, artist and first artwork',
      () async {
        final adapter = _Adapter(
          (request) => (
            200,
            {
              'nextPageToken': 'liked-next',
              'items': [
                {
                  'id': 'liked-id',
                  'snippet': {
                    'title': 'Liked song',
                    'channelTitle': 'Artist',
                    'thumbnails': {
                      'medium': {'url': 'https://example.com/liked'},
                    },
                  },
                  'contentDetails': {'duration': 'PT3M45S'},
                },
              ],
            },
          ),
        );
        dio.httpClientAdapter = adapter;
        final detail = (await api.fetchPlaylistDetail(
          accessToken: 'fixture-token',
          playlistId: 'LL',
          pageToken: 'liked-prev',
        ) as Success<PlaylistDetail>).value;
        expect(adapter.requests.single.uri.path, '/youtube/v3/videos');
        expect(adapter.requests.single.uri.queryParameters, {
          'part': 'snippet,contentDetails',
          'myRating': 'like',
          'maxResults': '50',
          'pageToken': 'liked-prev',
        });
        expect(detail.id, 'LL');
        expect(detail.title, 'Liked Videos & Music');
        expect(detail.continuationToken, 'liked-next');
        expect(detail.description, 'From your Google account');
        expect(detail.artworkUrl, 'https://example.com/liked');
        expect(detail.tracks.single.id, 'liked-id');
        expect(detail.tracks.single.artists.single.name, 'Artist');
        expect(detail.tracks.single.durationMs, 225000);
      },
    );

    for (final (status, reason, matcher) in [
      (
        401,
        '',
        isA<AuthRequiredFailure>().having(
          (e) => e.message,
          'message',
          contains('expired'),
        ),
      ),
      (
        403,
        'quotaExceeded',
        isA<NetworkFailure>().having(
          (e) => e.message,
          'message',
          contains('quota'),
        ),
      ),
      (
        403,
        'accessNotConfigured',
        isA<NetworkFailure>().having(
          (e) => e.message,
          'message',
          contains('Enable YouTube Data API v3'),
        ),
      ),
      (404, '', isA<UnavailableFailure>()),
    ]) {
      test('maps YouTube HTTP $status $reason to a friendly failure', () async {
        dio.httpClientAdapter = _Adapter(
          (_) => (
            status,
            {
              'error': {
                'errors': [
                  {'reason': reason},
                ],
              },
            },
          ),
        );
        final result = await api.fetchPlaylistDetail(
          accessToken: 'fixture-token',
          playlistId: 'LL',
        );
        expect((result as Failure<PlaylistDetail>).failure, matcher);
      });
    }

    test('maps socket errors to an offline failure', () async {
      dio.httpClientAdapter = _Adapter(
        (_) => throw const SocketException('offline'),
      );
      final result = await api.fetchMyPlaylists(accessToken: 'fixture-token');
      expect((result as Failure<BrowsePage>).failure, isA<OfflineFailure>());
    });
  });

  group('GoogleAuthController', () {
    ProviderContainer setup(
      FakeGoogleAuthGateway gateway, {
      String? clientId,
      Dio? http,
    }) {
      SharedPreferences.setMockInitialValues({
        if (clientId != null)
          SettingsController.storageKey: jsonEncode({
            'googleServerClientId': clientId,
          }),
      });
      return ProviderContainer.test(
        overrides: [
          googleAuthGatewayProvider.overrideWithValue(gateway),
          if (http != null) httpProvider.overrideWithValue(http),
        ],
      );
    }

    test('hydrates silently after reading the stored client ID', () async {
      final gateway = FakeGoogleAuthGateway(
        silent: (profile: googleProfile, hasYoutubeScope: false),
      );
      final container = setup(gateway, clientId: '  $googleClientId  ');
      final signedIn = Completer<GoogleAuthState>();
      final subscription = container.listen(googleAuthProvider, (_, next) {
        if (next.isSignedIn && !signedIn.isCompleted) signedIn.complete(next);
      });
      expect(subscription.read().status, GoogleAuthStatus.signedOut);
      final auth = await signedIn.future;
      expect(gateway.silentClientId, googleClientId);
      expect(gateway.signInClientId, isNull);
      expect(auth.profile, googleProfile);
      expect(auth.hasYoutubeScope, isFalse);
      await expectLater(
        container.read(googleAuthProvider.notifier).requireAccessToken(),
        throwsA(isA<AuthRequiredFailure>()),
      );
      expect(gateway.tokenRequests, [false]);
    });

    test(
      'publishes interactive sign-in and obtains tokens on demand',
      () async {
        final gateway = FakeGoogleAuthGateway();
        final container = setup(gateway, clientId: googleClientId);
        final controller = container.read(googleAuthProvider.notifier);
        final future = controller.signIn();
        expect(
          container.read(googleAuthProvider).status,
          GoogleAuthStatus.signingIn,
        );
        expect(await future, isTrue);
        final auth = container.read(googleAuthProvider);
        expect(gateway.signInClientId, googleClientId);
        expect(auth.profile, googleProfile);
        expect(auth.hasYoutubeScope, isTrue);
        expect(await controller.requireAccessToken(), 'fixture-token');
        expect(
          await controller.requireAccessToken(interactive: true),
          'fixture-token',
        );
        expect(gateway.tokenRequests, [false, true]);
      },
    );

    test('a canceled sign-in returns to signed out without an error', () async {
      final container = setup(
        FakeGoogleAuthGateway(interactive: null),
        clientId: googleClientId,
      );
      expect(
        await container.read(googleAuthProvider.notifier).signIn(),
        isFalse,
      );
      expect(
        container.read(googleAuthProvider).status,
        GoogleAuthStatus.signedOut,
      );
      expect(container.read(googleAuthProvider).error, isNull);
    });

    test(
      'a missing client ID surfaces configuration help without plugin calls',
      () async {
        final gateway = FakeGoogleAuthGateway();
        final container = setup(gateway);
        expect(
          await container.read(googleAuthProvider.notifier).signIn(),
          isFalse,
        );
        expect(container.read(googleAuthProvider).error, contains('Configure'));
        expect(gateway.silentClientId, isNull);
        await expectLater(
          PluginGoogleAuthGateway().signIn(serverClientId: '   '),
          throwsA(
            isA<GoogleSignInConfigFailure>().having(
              (e) => e.message,
              'message',
              contains('GOOGLE_SERVER_CLIENT_ID'),
            ),
          ),
        );
      },
    );

    test(
      'sign-out clears both watched playlist families and blocks requests',
      () async {
        final gateway = FakeGoogleAuthGateway();
        final adapter = _Adapter((_) => (200, {'items': []}));
        final dio = Dio()..httpClientAdapter = adapter;
        addTearDown(() => dio.close(force: true));
        final container = setup(gateway, clientId: googleClientId, http: dio);
        final controller = container.read(googleAuthProvider.notifier);
        final playlists = youtubeAccountPlaylistsProvider(null);
        final detail = youtubeAccountPlaylistProvider((
          id: 'LL',
          continuation: null,
        ));
        final shelf = container.listen(playlists, (_, _) {});
        final playlist = container.listen(detail, (_, _) {});
        expect((await container.read(playlists.future)).shelves, isEmpty);
        expect(await controller.signIn(), isTrue);
        expect((await container.read(playlists.future)).shelves, hasLength(1));
        expect((await container.read(detail.future)).id, 'LL');
        expect(adapter.requests, hasLength(2));

        await controller.signOut();
        expect(gateway.signOutCalls, 1);
        expect(container.read(googleAuthProvider).isSignedIn, isFalse);
        expect((await container.read(playlists.future)).shelves, isEmpty);
        await expectLater(
          container.read(detail.future),
          throwsA(isA<AuthRequiredFailure>()),
        );
        expect(shelf.read().value!.shelves, isEmpty);
        expect(playlist.read().error, isA<AuthRequiredFailure>());
        expect(adapter.requests, hasLength(2));
      },
    );
  });
}
