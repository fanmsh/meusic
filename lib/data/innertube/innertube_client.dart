import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/innertube_clients.dart' as profiles;
import '../../core/utils/result.dart';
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
    CancelToken? cancelToken,
  }) async {
    if (_visitor == null && !anonymous) await (_bootstrap ??= _fetchVisitor());
    final visitor = anonymous ? null : _visitor;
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
          'client': profile.contextClient(hl: hl, gl: gl, visitorData: visitor),
        },
        ...payload,
      },
      cancelToken: cancelToken,
      options: Options(
        headers: profile.apiHeaders(language: hl, visitorData: visitor),
      ),
    );
    final data = object(response.data);
    if (data.isEmpty) {
      throw const ParseFailure('Expected an InnerTube JSON object.');
    }
    final captured = string(object(data['responseContext'])['visitorData']);
    if (captured != null && !anonymous) await _save(captured);
    return data;
  }

  Future<JsonMap> browse(
    String browseId, {
    String? params,
    String? continuation,
    CancelToken? cancelToken,
  }) => _post(
    'browse',
    {if (continuation == null) 'browseId': browseId, 'params': ?params},
    continuation: continuation,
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
  Future<JsonMap> suggestions(String input) =>
      _post('music/get_search_suggestions', {'input': input});
  Future<JsonMap> next(
    String videoId, {
    String? playlistId,
    String? continuation,
    CancelToken? cancelToken,
  }) => _post(
    'next',
    {'videoId': videoId, 'playlistId': ?playlistId},
    continuation: continuation,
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
}
