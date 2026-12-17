import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/innertube_clients.dart' as profiles;
import '../../core/utils/result.dart';
import '../auth/google_auth_service.dart';
import '../models/catalog_models.dart';
import '../models/track.dart';
import 'json_read.dart';

class InnerTubeClient {
  InnerTubeClient(this._http, this._prefs, {this.hl = 'en', this.gl}) {
    _visitor = _prefs.getString(_visitorKey);
  }
  final Dio _http;
  final SharedPreferences _prefs;
  final String hl;
  final String? gl;
  static const _visitorKey = 'innertube.visitorData';
  String? _visitor;
  Future<void>? _bootstrap;
  YouTubeSession? _session;
  void Function(String scopeKey, String message)? onAuthExpired;

  void setSession(YouTubeSession? session) {
    _session = session != null && session.isValid ? session : null;
  }

  String get sessionScopeKey => _session?.scopeKey ?? 'anonymous';
  bool get isSignedIn => _session?.isValid == true;

  Future<void> _save(String value) async {
    if (value == _visitor) return;
    _visitor = value;
    await _prefs.setString(_visitorKey, value);
  }

  Future<void> _fetchVisitor() async {
    try {
      final response = await _http.get<String>(
        '${profiles.InnerTubeClients.musicOrigin}/sw.js_data',
        options: Options(
          responseType: ResponseType.plain,
          headers: {
            'User-Agent': profiles.InnerTubeClients.browserUserAgent,
            'Accept-Language': hl,
          },
        ),
      );
      final raw = (response.data ?? '').trimLeft().replaceFirst(
        RegExp(r"^\)\]\}'"),
        '',
      );
      final json = jsonDecode(raw);
      final visitor = string(field(json, 'visitorData')) ?? _findVisitor(json);
      if (visitor != null && _visitor == null) await _save(visitor);
    } on DioException {
      // Anonymous requests can still acquire visitorData from responseContext.
    } on FormatException {
      // The bootstrap endpoint may respond with HTML instead of JSON.
    }
  }

  String? _findVisitor(Object? node) {
    if (node is String &&
        RegExp(r'^Cgt[A-Za-z0-9_-]{10,}(?:%3[Dd]|=)*$').hasMatch(node)) {
      return node;
    }
    final children = node is List ? array(node) : object(node).values;
    for (final child in children) {
      final found = _findVisitor(child);
      if (found != null) return found;
    }
    return null;
  }

  Future<JsonMap> _post(
    String endpoint,
    JsonMap payload, {
    profiles.InnerTubeClient profile = profiles.InnerTubeClients.webRemix,
    String? continuation,
    bool anonymous = false,
    YouTubeSession? sessionOverride,
    CancelToken? cancelToken,
  }) async {
    final candidateSession = anonymous ? null : (sessionOverride ?? _session);
    final originAllowed =
        profile.origin == profiles.InnerTubeClients.musicOrigin ||
        profile.origin == profiles.InnerTubeClients.youtubeOrigin;
    final authSession =
        profile.loginSupported &&
            originAllowed &&
            candidateSession != null &&
            candidateSession.isValid
        ? candidateSession
        : null;
    final sapisid = authSession == null
        ? null
        : extractSapisid(authSession.cookie);
    final auth = (authSession != null && sapisid != null)
        ? (session: authSession, sapisid: sapisid)
        : null;

    if (!anonymous && _visitor == null && auth?.session.visitorData == null) {
      await (_bootstrap ??= _fetchVisitor());
    }
    final visitor = anonymous
        ? null
        : (auth != null ? (auth.session.visitorData ?? _visitor) : _visitor);
    final versionOverride =
        auth != null && profile.name == profiles.InnerTubeClients.webRemix.name
        ? auth.session.clientVersion
        : null;

    final headers = <String, String>{
      ...profile.apiHeaders(
        language: hl,
        visitorData: visitor,
        clientVersionOverride: versionOverride,
      ),
      if (auth != null) ...{
        'Cookie': auth.session.cookie,
        'Authorization': buildSapisidHash(auth.sapisid, origin: profile.origin),
        'X-Goog-AuthUser': auth.session.authUser,
        if (auth.session.pageId != null && auth.session.pageId!.isNotEmpty)
          'X-Goog-PageId': auth.session.pageId!,
      },
    };

    try {
      final response = await _http.post<Object?>(
        '${profile.origin}/youtubei/v1/$endpoint',
        queryParameters: {
          'prettyPrint': 'false',
          'hl': hl,
          if (continuation != null) ...{
            'continuation': continuation,
            'ctoken': continuation,
          },
        },
        data: {
          'context': {
            'client': profile.contextClient(
              hl: hl,
              gl: gl,
              visitorData: visitor,
              clientVersionOverride: versionOverride,
            ),
            'user': {
              'lockedSafetyMode': false,
              if (auth != null &&
                  auth.session.dataSyncId != null &&
                  auth.session.dataSyncId!.isNotEmpty)
                'onBehalfOfUser': auth.session.dataSyncId!,
            },
          },
          ...payload,
        },
        cancelToken: cancelToken,
        options: Options(
          headers: headers,
          followRedirects: auth == null,
        ),
      );
      final data = object(response.data);
      if (data.isEmpty) {
        throw const ParseFailure('Expected an InnerTube JSON object.');
      }
      final captured = string(object(data['responseContext'])['visitorData']);
      if (captured != null && !anonymous && auth == null) {
        await _save(captured);
      }
      return data;
    } on DioException catch (error) {
      if (auth != null &&
          sessionOverride == null &&
          error.response?.statusCode == 401) {
        onAuthExpired?.call(
          auth.session.scopeKey,
          'Your YouTube Music session expired. Please sign in again.',
        );
      }
      rethrow;
    }
  }

  Future<JsonMap> browse(
    String browseId, {
    String? params,
    String? continuation,
    bool anonymous = false,
    CancelToken? cancelToken,
  }) => _post(
    'browse',
    {if (continuation == null) 'browseId': browseId, 'params': ?params},
    continuation: continuation,
    anonymous: anonymous,
    cancelToken: cancelToken,
  );
  Future<JsonMap> search(
    String query, {
    SearchFilter filter = SearchFilter.all,
    String? continuation,
  }) => _post('search', {
    if (continuation == null) 'query': query,
    'params': ?profiles.InnerTubeClients.searchParams[filter],
  }, continuation: continuation);
  Future<JsonMap> suggestions(String input) => _post(
    'music/get_search_suggestions',
    {'input': input},
    anonymous: true,
  );
  Future<JsonMap> next(
    String videoId, {
    String? playlistId,
    String? continuation,
    bool anonymous = false,
    CancelToken? cancelToken,
  }) => _post(
    'next',
    {'videoId': videoId, 'playlistId': ?playlistId},
    continuation: continuation,
    anonymous: anonymous,
    cancelToken: cancelToken,
  );
  Future<JsonMap> player(
    String videoId, {
    required profiles.InnerTubeClient profile,
  }) => _post('player', {'videoId': videoId}, profile: profile);
  Future<JsonMap> lyricsBrowse(String browseId, {CancelToken? cancelToken}) =>
      _post(
        'browse',
        {'browseId': browseId},
        profile: profiles.InnerTubeClients.androidMusic,
        anonymous: true,
        cancelToken: cancelToken,
      );
  Future<JsonMap> accountMenu({
    YouTubeSession? sessionOverride,
    CancelToken? cancelToken,
  }) => _post(
    'account/account_menu',
    const {},
    sessionOverride: sessionOverride,
    cancelToken: cancelToken,
  );
}
