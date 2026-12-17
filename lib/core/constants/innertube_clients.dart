import '../../data/models/catalog_models.dart';

/// Pinned request identities, not a playback fallback ordering.
class InnerTubeClient {
  const InnerTubeClient(
    this.name,
    this.id,
    this.version,
    this.userAgent, {
    this.origin = InnerTubeClients.musicOrigin,
    this.device = const {},
    this.loginSupported = false,
    this.signatureTimestamp = false,
    this.webPoToken = false,
    this.includeUserAgentInContext = false,
  });
  final String name, version, userAgent, origin;
  final int id;
  final Map<String, Object> device;
  final bool loginSupported,
      signatureTimestamp,
      webPoToken,
      includeUserAgentInContext;

  Map<String, String> apiHeaders({
    String language = 'en-US',
    String? visitorData,
    String? clientVersionOverride,
  }) {
    final effectiveVersion =
        clientVersionOverride != null && clientVersionOverride.trim().isNotEmpty
        ? clientVersionOverride.trim()
        : version;
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Accept-Language': language,
      'User-Agent': userAgent,
      'Origin': origin,
      'X-Origin': origin,
      'Referer': '$origin/',
      'X-Goog-Api-Format-Version': '1',
      'X-YouTube-Client-Name': '$id',
      'X-YouTube-Client-Version': effectiveVersion,
      'X-Goog-Visitor-Id': ?visitorData,
    };
  }

  Map<String, Object> contextClient({
    String hl = 'en',
    String? gl,
    String? visitorData,
    String? clientVersionOverride,
  }) {
    final effectiveVersion =
        clientVersionOverride != null && clientVersionOverride.trim().isNotEmpty
        ? clientVersionOverride.trim()
        : version;
    return {
      ...device,
      'clientName': name,
      'clientVersion': effectiveVersion,
      'hl': hl,
      'gl': ?gl,
      'visitorData': ?visitorData,
      if (includeUserAgentInContext) 'userAgent': userAgent,
    };
  }
}

abstract final class InnerTubeClients {
  static const musicOrigin = 'https://music.youtube.com';
  static const youtubeOrigin = 'https://www.youtube.com';
  static const musicApi = '$musicOrigin/youtubei/v1/';

  // BitChord uses Chrome for catalog calls, including its Android Music lyric browse.
  static const browserUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36';
  static const _tvApiAgent =
      'Mozilla/5.0 (ChromiumStylePlatform) Cobalt/25.lts.30.1034943-gold '
      '(unlike Gecko), Unknown_TV_Unknown_0/Unknown (Unknown, Unknown)';
  static const _tvCdnAgent =
      'Mozilla/5.0(SMART-TV; Linux; Tizen 4.0.0.2) AppleWebkit/605.1.15 '
      '(KHTML, like Gecko) SamsungBrowser/9.2 TV Safari/605.1.15';
  static const _vrLegacyAgent =
      'com.google.android.apps.youtube.vr.oculus/1.43.32 '
      '(Linux; U; Android 12; en_US; Quest 3; Build/SQ3A.220605.009.A1; Cronet/107.0.5284.2)';
  static const _vrAgent =
      'com.google.android.apps.youtube.vr.oculus/1.65.10 '
      '(Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';
  static const _iosAgent =
      'com.google.ios.youtube/21.26.4 '
      '(iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';

  static const webRemix = InnerTubeClient(
    'WEB_REMIX',
    67,
    '1.20260707.12.00',
    browserUserAgent,
    loginSupported: true,
    signatureTimestamp: true,
    webPoToken: true,
  );
  static const visionOs = InnerTubeClient(
    'VISIONOS',
    101,
    '0.1',
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 '
        '(KHTML, like Gecko) Version/18.0 Safari/605.1.15',
    device: {
      'osName': 'visionOS',
      'osVersion': '1.3.21O771',
      'deviceMake': 'Apple',
      'deviceModel': 'RealityDevice14,1',
    },
  );
  static const visionOs102 = InnerTubeClient(
    'VISIONOS',
    101,
    '1.02',
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 '
        '(KHTML, like Gecko) Version/26.0 Safari/605.1.15',
    device: {
      'osName': 'visionOS',
      'osVersion': '26.5.23O471',
      'deviceMake': 'Apple',
      'deviceModel': 'RealityDevice17,1',
    },
  );
  static const androidVrLegacy = InnerTubeClient(
    'ANDROID_VR',
    28,
    '1.43.32',
    _vrLegacyAgent,
    includeUserAgentInContext: true,
    device: {
      'osName': 'Android',
      'osVersion': '12',
      'deviceMake': 'Oculus',
      'deviceModel': 'Quest 3',
      'androidSdkVersion': 32,
    },
  );
  static const androidVr = InnerTubeClient(
    'ANDROID_VR',
    28,
    '1.65.10',
    _vrAgent,
    includeUserAgentInContext: true,
    device: {
      'osName': 'Android',
      'osVersion': '12L',
      'deviceMake': 'Oculus',
      'deviceModel': 'Quest 3',
      'androidSdkVersion': 32,
    },
  );
  static const ios = InnerTubeClient(
    'IOS',
    5,
    '21.26.4',
    _iosAgent,
    origin: youtubeOrigin,
    includeUserAgentInContext: true,
    device: {
      'osName': 'iPhone',
      'osVersion': '18.3.2.22D82',
      'deviceMake': 'Apple',
      'deviceModel': 'iPhone16,2',
    },
  );
  static const tvSimply = InnerTubeClient(
    'TVHTML5_SIMPLY',
    75,
    '1.0',
    _tvApiAgent,
    signatureTimestamp: true,
    webPoToken: true,
  );
  static const androidMusic = InnerTubeClient(
    'ANDROID_MUSIC',
    21,
    '7.21.50',
    browserUserAgent,
  );
  static const iosMusic = InnerTubeClient(
    'IOS_MUSIC',
    26,
    '7.01.05',
    'com.google.ios.youtubemusic/7.01.05 (iPhone16,2; U; CPU iOS 18_2 like Mac OS X;)',
    device: {
      'osName': 'iOS',
      'osVersion': '18.2.22C152',
      'deviceMake': 'Apple',
      'deviceModel': 'iPhone16,2',
    },
  );

  static const profiles = [
    webRemix,
    visionOs,
    visionOs102,
    androidVrLegacy,
    androidVr,
    ios,
    tvSimply,
    androidMusic,
    iosMusic,
  ];

  /// BitChord's fallback for signed CDN URLs without extractor-supplied headers.
  /// Returns no headers for unrelated hosts. Native profiles carry only a UA.
  static Map<String, String> cdnHeaders(Uri url, {String countryCode = 'US'}) {
    final host = url.host.toLowerCase();
    if (url.scheme != 'https' ||
        !(host == 'googlevideo.com' || host.endsWith('.googlevideo.com'))) {
      return const {};
    }
    final client = url.queryParameters['c']?.toUpperCase() ?? '';
    final version = url.queryParameters['cver'];
    final String agent;
    String? origin;
    if (client == 'WEB_REMIX') {
      agent = browserUserAgent;
      origin = musicOrigin;
    } else if (client.startsWith('WEB') || client == 'MWEB') {
      agent = browserUserAgent;
      origin = youtubeOrigin;
    } else if (client.startsWith('TVHTML5')) {
      agent = _tvCdnAgent;
      origin = youtubeOrigin;
    } else if (client == 'ANDROID_VR') {
      agent = version == androidVrLegacy.version ? _vrLegacyAgent : _vrAgent;
    } else if (client == 'ANDROID_MUSIC') {
      agent =
          'com.google.android.apps.youtube.music/8.39.42 '
          '(Linux; U; Android 15; en_US; Pixel 9 Pro; Build/AP4A.250205.002) gzip';
    } else if (client.startsWith('ANDROID')) {
      agent =
          'com.google.android.youtube/21.26.364 '
          '(Linux; U; Android 15; en_US; Pixel 9 Pro; Build/AP4A.250205.002; Cronet/132.0.6834.79) gzip';
    } else if (client == 'VISIONOS') {
      // NewPipeExtractor v0.26.3 uses its own constants, not the API profile.
      agent = version == visionOs102.version
          ? 'com.google.visionos.youtube/1.02(RealityDevice17,1; U; CPU visionOS '
                '26_5_0 like Mac OS X; $countryCode)'
          : 'com.google.visionos.youtube/1.02(RealityDevice14,1; U; CPU visionOS '
                '25_6_0 like Mac OS X; $countryCode)';
    } else if (client.startsWith('IOS') && version == '21.29.1') {
      agent = 'com.google.ios.youtube/21.29.1 (iPhone16,2; U; CPU iOS 18_5 like Mac OS X;)';
    } else {
      agent = _iosAgent;
    }
    return {
      'User-Agent': agent,
      if (origin != null) ...{'Origin': origin, 'Referer': '$origin/'},
    };
  }

  static const searchParams = <SearchFilter, String?>{
    SearchFilter.all: null,
    SearchFilter.songs: 'EgWKAQIIAWoKEAkQChAFEAMQBA==',
    SearchFilter.videos: 'EgWKAQIQAWoKEAkQChAFEAMQBA==',
    SearchFilter.albums: 'EgWKAQIYAWoKEAkQChAFEAMQBA==',
    SearchFilter.artists: 'EgWKAQIgAWoKEAkQChAFEAMQBA==',
    SearchFilter.playlists: 'EgWKAQIoAWoKEAkQChAFEAMQBA==',
  };
  static const librarySearchParams = 'agIYBA==';
}

abstract final class MusicBrowseIds {
  static const home = 'FEmusic_home';
  static const newReleases = 'FEmusic_new_releases';
  static const explore = 'FEmusic_explore';
  static const moodsAndGenres = 'FEmusic_moods_and_genres';
  static const moodCategory = 'FEmusic_moods_and_genres_category';
  static const charts = 'FEmusic_charts';
  static const chartsExploreParams = 'sgYPRkVtdXNpY19leHBsb3Jl';
  static const mixedForYou = 'FEmusic_mixed_for_you';
  static const history = 'FEmusic_history';
  static const likedVideos = 'FEmusic_liked_videos';
  static const likedAlbums = 'FEmusic_liked_albums';
  static const likedPlaylists = 'FEmusic_liked_playlists';
  static const trackArtists = 'FEmusic_library_corpus_track_artists';
  static const artists = 'FEmusic_library_corpus_artists';
  static const nonMusicAudio = 'FEmusic_library_non_music_audio_list';
  static const likedMusic = 'VLLM';
}
