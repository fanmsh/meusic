import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../../core/constants/innertube_clients.dart';
import '../../core/utils/result.dart';
import '../models/track.dart';

const sapisidCookieNames = <String>[
  'SAPISID',
  '__Secure-3PAPISID',
  '__Secure-1PAPISID',
];

String? normalizeDataSyncId(String? raw) {
  final value = raw?.trim();
  if (value == null || value.isEmpty) return null;
  final split = value.indexOf('||');
  if (split < 0) return value;
  final delegated = value.substring(split + 2).trim();
  if (delegated.isNotEmpty) return delegated;
  final primary = value.substring(0, split).trim();
  return primary.isNotEmpty ? primary : null;
}

String? extractSapisid(String cookieHeader) {
  final parsed = <String, String>{};
  for (final rawEntry in cookieHeader.split(';')) {
    final eqIndex = rawEntry.indexOf('=');
    if (eqIndex <= 0) continue;
    final name = rawEntry.substring(0, eqIndex).trim();
    final value = rawEntry.substring(eqIndex + 1).trim();
    if (name.isEmpty || value.isEmpty) continue;
    parsed.putIfAbsent(name, () => value);
  }
  for (final key in sapisidCookieNames) {
    if (parsed[key] case final secret?) return secret;
  }
  return null;
}

bool hasValidApiSid(String cookieHeader) => extractSapisid(cookieHeader) != null;

String buildSapisidHash(
  String sapisid, {
  String origin = InnerTubeClients.musicOrigin,
  int? timestampSeconds,
}) {
  final timestamp =
      timestampSeconds ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
  final digest = sha1.convert(utf8.encode('$timestamp $sapisid $origin'));
  return 'SAPISIDHASH ${timestamp}_$digest';
}

final class GoogleAccountProfile {
  const GoogleAccountProfile({
    required this.id,
    required this.email,
    this.displayName,
    this.photoUrl,
    this.isBrandAccount = false,
  });

  final String id;
  final String email;
  final String? displayName;
  final String? photoUrl;
  final bool isBrandAccount;

  GoogleAccountProfile copyWith({
    String? id,
    String? email,
    String? displayName,
    String? photoUrl,
    bool? isBrandAccount,
  }) => GoogleAccountProfile(
    id: id ?? this.id,
    email: email ?? this.email,
    displayName: displayName ?? this.displayName,
    photoUrl: photoUrl ?? this.photoUrl,
    isBrandAccount: isBrandAccount ?? this.isBrandAccount,
  );

  JsonMap toJson() => {
    'id': id,
    'email': email,
    'displayName': displayName,
    'photoUrl': photoUrl,
    'isBrandAccount': isBrandAccount,
  };

  factory GoogleAccountProfile.fromJson(JsonMap json) {
    final name = json['displayName'] as String?;
    final email = json['email'] as String? ?? '';
    final id = json['id'] as String?;
    return GoogleAccountProfile(
      id: (id != null && id.isNotEmpty)
          ? id
          : (email.isNotEmpty ? email : (name ?? 'ytmusic')),
      email: email,
      displayName: name,
      photoUrl: json['photoUrl'] as String?,
      isBrandAccount: json['isBrandAccount'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GoogleAccountProfile &&
          id == other.id &&
          email == other.email &&
          displayName == other.displayName &&
          photoUrl == other.photoUrl &&
          isBrandAccount == other.isBrandAccount;

  @override
  int get hashCode => Object.hash(id, email, displayName, photoUrl, isBrandAccount);
}

enum GoogleAuthStatus { signedOut, signingIn, signedIn }

enum WebSessionMode { signIn, switchChannel }

final class YouTubeSession {
  const YouTubeSession({
    required this.cookie,
    this.pageId,
    this.dataSyncId,
    this.authUser = '0',
    this.visitorData,
    this.clientVersion,
    this.profile,
  });

  final String cookie;
  final String? pageId;
  final String? dataSyncId;
  final String authUser;
  final String? visitorData;
  final String? clientVersion;
  final GoogleAccountProfile? profile;

  bool get isValid => cookie.trim().isNotEmpty && hasValidApiSid(cookie);

  bool get isBrandAccount =>
      (pageId != null && pageId!.isNotEmpty) || (profile?.isBrandAccount ?? false);

  String get scopeKey {
    final material = [
      cookie,
      pageId ?? '',
      dataSyncId ?? '',
      authUser,
      profile?.id ?? '',
    ].join('|');
    return sha256.convert(utf8.encode(material)).toString().substring(0, 16);
  }

  YouTubeSession copyWith({
    String? cookie,
    String? pageId,
    String? dataSyncId,
    String? authUser,
    String? visitorData,
    String? clientVersion,
    GoogleAccountProfile? profile,
  }) => YouTubeSession(
    cookie: cookie ?? this.cookie,
    pageId: pageId ?? this.pageId,
    dataSyncId: dataSyncId ?? this.dataSyncId,
    authUser: authUser ?? this.authUser,
    visitorData: visitorData ?? this.visitorData,
    clientVersion: clientVersion ?? this.clientVersion,
    profile: profile ?? this.profile,
  );

  JsonMap toJson() => {
    'cookie': cookie,
    'pageId': pageId,
    'dataSyncId': dataSyncId,
    'authUser': authUser,
    'visitorData': visitorData,
    'clientVersion': clientVersion,
    if (profile != null) 'profile': profile!.toJson(),
  };

  static YouTubeSession? fromRawMap(Map<Object?, Object?> raw) {
    String? opt(String key) {
      final value = raw[key];
      if (value is! String) return null;
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    final cookie = opt('cookie');
    if (cookie == null || !hasValidApiSid(cookie)) return null;
    final pageId = opt('pageId');
    final dataSyncId = pageId ?? normalizeDataSyncId(opt('dataSyncId'));
    final authUser = opt('authUser') ?? '0';
    final profileRaw = raw['profile'];
    GoogleAccountProfile? profile;
    if (profileRaw is Map) {
      final typed = <String, Object?>{
        for (final entry in profileRaw.entries)
          if (entry.key is String) entry.key as String: entry.value,
      };
      profile = GoogleAccountProfile.fromJson(typed);
    }
    return YouTubeSession(
      cookie: cookie,
      pageId: pageId,
      dataSyncId: dataSyncId,
      authUser: authUser,
      visitorData: opt('visitorData'),
      clientVersion: opt('clientVersion'),
      profile: profile,
    );
  }

  @override
  String toString() =>
      'YouTubeSession(authUser: $authUser, pageId: $pageId, '
      'hasDataSyncId: ${dataSyncId != null}, '
      'profile: ${profile?.displayName ?? profile?.email ?? 'unverified'}, '
      'scope: $scopeKey)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YouTubeSession &&
          cookie == other.cookie &&
          pageId == other.pageId &&
          dataSyncId == other.dataSyncId &&
          authUser == other.authUser &&
          visitorData == other.visitorData &&
          clientVersion == other.clientVersion &&
          profile == other.profile;

  @override
  int get hashCode => Object.hash(
    cookie,
    pageId,
    dataSyncId,
    authUser,
    visitorData,
    clientVersion,
    profile,
  );
}

abstract interface class GoogleAuthGateway {
  Future<YouTubeSession?> loadStoredSession();
  Future<void> saveSession(YouTubeSession session);
  Future<void> clearSession();
  Future<YouTubeSession?> openWebLogin({
    required WebSessionMode mode,
    String? initialCookie,
    bool isDark = false,
  });
}

final class MethodChannelGoogleAuthGateway implements GoogleAuthGateway {
  static const _channel = MethodChannel('com.meusic.app/ytmusic_auth');

  @override
  Future<YouTubeSession?> loadStoredSession() async {
    try {
      final raw = await _channel.invokeMethod<String>('loadSession');
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<Object?, Object?>) return null;
      final session = YouTubeSession.fromRawMap(decoded);
      return session != null && session.isValid ? session : null;
    } on MissingPluginException {
      return null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  @override
  Future<void> saveSession(YouTubeSession session) async {
    if (!session.isValid) {
      throw const AuthRequiredFailure('Cannot save an incomplete YouTube session.');
    }
    try {
      await _channel.invokeMethod<void>('saveSession', {
        'json': jsonEncode(session.toJson()),
      });
    } on MissingPluginException {
      // Ignore on unsupported test/desktop targets.
    }
  }

  @override
  Future<void> clearSession() async {
    try {
      await _channel.invokeMethod<void>('clearSession');
    } on MissingPluginException {
      // Ignore on unsupported test/desktop targets.
    }
  }

  @override
  Future<YouTubeSession?> openWebLogin({
    required WebSessionMode mode,
    String? initialCookie,
    bool isDark = false,
  }) async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'openLogin',
        {
          'mode': mode.name,
          'isDark': isDark,
          if (initialCookie != null && initialCookie.trim().isNotEmpty)
            'initialCookie': initialCookie,
        },
      );
      if (raw == null) return null;
      final session = YouTubeSession.fromRawMap(raw);
      return session != null && session.isValid ? session : null;
    } on MissingPluginException {
      throw const UnavailableFailure(
        'YouTube Music web sign-in is only supported on Android.',
      );
    }
  }
}
