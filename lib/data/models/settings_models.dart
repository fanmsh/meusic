import '../../core/utils/audio_effects.dart';
import 'playlist_models.dart';
import 'track.dart';

enum AudioQuality { low, medium, high, auto }

enum AppThemeMode { system, dark, oled, light }

enum PlayerBackgroundStyle { dynamicMesh, ambientWash, minimalDark }

enum BackupInterval { off, daily, weekly }

const _unchanged = Object();

class MeusicSettings {
  MeusicSettings({
    this.wifiQuality = AudioQuality.auto,
    this.mobileQuality = AudioQuality.auto,
    this.themeMode = AppThemeMode.system,
    this.backgroundStyle = PlayerBackgroundStyle.dynamicMesh,
    this.autoplayEnabled = true,
    this.glassEnabled = true,
    this.reducedMotion = false,
    this.listeningHistoryEnabled = true,
    this.loudnessNormalization = false,
    this.playbackSpeed = 1.0,
    this.skipSilence = false,
    this.playbackPitch = 1.0,
    this.crossfadeSeconds = 0,
    this.equalizerEnabled = false,
    this.equalizerPreset = 'flat',
    Iterable<double> equalizerBandGainsDb = const <double>[],
    this.roomRelayUrl = defaultRoomRelayUrl,
    this.hapticsEnabled = true,
    this.keepScreenOn = false,
    this.hidePlayerHandle = false,
    this.showLyricPreview = true,
    this.hideCategoryChips = false,
    this.speedDialEnabled = false,
    this.autoBackupInterval = BackupInterval.off,
    this.lastAutoBackupMs,
    Iterable<HomeSectionPref> homeSections = const [],
  }) : equalizerBandGainsDb = List.unmodifiable(equalizerBandGainsDb),
       homeSections = List.unmodifiable(homeSections);
  final AudioQuality wifiQuality, mobileQuality;
  final AppThemeMode themeMode;
  final PlayerBackgroundStyle backgroundStyle;
  final bool autoplayEnabled,
      glassEnabled,
      reducedMotion,
      listeningHistoryEnabled;
  final List<HomeSectionPref> homeSections;
  final bool loudnessNormalization;
  final bool hapticsEnabled;
  final bool keepScreenOn;
  final bool hidePlayerHandle;
  final bool showLyricPreview;
  final bool hideCategoryChips;
  final bool speedDialEnabled;
  final BackupInterval autoBackupInterval;
  final int? lastAutoBackupMs;
  final double playbackSpeed;
  final bool skipSilence;
  final double playbackPitch;
  final int crossfadeSeconds;
  final bool equalizerEnabled;
  final String equalizerPreset;
  final List<double> equalizerBandGainsDb;
  final String roomRelayUrl;
  static const defaultRoomRelayUrl = 'wss://sync.limusic.app/ws';

  factory MeusicSettings.fromJson(JsonMap json) {
    T option<T extends Enum>(String key, List<T> values, T fallback) =>
        values.where((value) => value.name == json[key]).firstOrNull ??
        fallback;
    bool flag(String key, bool fallback) => switch (json[key]) {
      final bool value => value,
      _ => fallback,
    };
    final speed = json['playbackSpeed'];
    final pitch = json['playbackPitch'];
    final crossfade = json['crossfadeSeconds'];
    final url = json['roomRelayUrl'];
    final uri = url is String ? Uri.tryParse(url) : null;
    return MeusicSettings(
      wifiQuality: option(
        'wifiQuality',
        AudioQuality.values,
        AudioQuality.auto,
      ),
      mobileQuality: option(
        'mobileQuality',
        AudioQuality.values,
        AudioQuality.auto,
      ),
      themeMode: option('themeMode', AppThemeMode.values, AppThemeMode.system),
      backgroundStyle: option(
        'backgroundStyle',
        PlayerBackgroundStyle.values,
        PlayerBackgroundStyle.dynamicMesh,
      ),
      autoplayEnabled: flag('autoplayEnabled', true),
      glassEnabled: flag('glassEnabled', true),
      reducedMotion: flag('reducedMotion', false),
      listeningHistoryEnabled: flag('listeningHistoryEnabled', true),
      loudnessNormalization: flag('loudnessNormalization', false),
      hapticsEnabled: flag('hapticsEnabled', true),
      keepScreenOn: flag('keepScreenOn', false),
      hidePlayerHandle: flag('hidePlayerHandle', false),
      showLyricPreview: flag('showLyricPreview', true),
      hideCategoryChips: flag('hideCategoryChips', false),
      speedDialEnabled: flag('speedDialEnabled', false),
      autoBackupInterval: option(
        'autoBackupInterval',
        BackupInterval.values,
        BackupInterval.off,
      ),
      lastAutoBackupMs: switch (json['lastAutoBackupMs']) {
        final int value when value >= 0 => value,
        _ => null,
      },
      playbackSpeed: speed is num && speed.isFinite
          ? speed.toDouble().clamp(.5, 2)
          : 1,
      skipSilence: flag('skipSilence', false),
      playbackPitch: pitch is num && pitch.isFinite
          ? pitch.toDouble().clamp(.5, 2)
          : 1.0,
      crossfadeSeconds: switch (crossfade) {
        final int value => value.clamp(0, 12),
        final num value when value.isFinite => value.round().clamp(0, 12),
        _ => 0,
      },
      equalizerEnabled: flag('equalizerEnabled', false),
      equalizerPreset: EqualizerPreset.fromId(switch (json['equalizerPreset']) {
        final String s => s,
        _ => null,
      }).id,
      equalizerBandGainsDb: switch (json['equalizerBandGainsDb']) {
        final List<Object?> items => items
            .whereType<num>()
            .where((v) => v.isFinite)
            .map((v) => v.toDouble().clamp(-24.0, 24.0).toDouble()),
        _ => const <double>[],
      },
      roomRelayUrl:
          uri != null &&
              (uri.scheme == 'ws' || uri.scheme == 'wss') &&
              uri.host.isNotEmpty
          ? url as String
          : defaultRoomRelayUrl,
      homeSections: switch (json['homeSections']) {
        final List<Object?> items =>
          items
              .whereType<JsonMap>()
              .where(
                (item) =>
                    item['sectionId'] is String &&
                    item['position'] is int &&
                    (item['visible'] == null || item['visible'] is bool),
              )
              .map(HomeSectionPref.fromJson),
        _ => const [],
      },
    );
  }

  JsonMap toJson() => {
    'wifiQuality': wifiQuality.name,
    'mobileQuality': mobileQuality.name,
    'themeMode': themeMode.name,
    'backgroundStyle': backgroundStyle.name,
    'autoplayEnabled': autoplayEnabled,
    'glassEnabled': glassEnabled,
    'reducedMotion': reducedMotion,
    'listeningHistoryEnabled': listeningHistoryEnabled,
    'loudnessNormalization': loudnessNormalization,
    'hapticsEnabled': hapticsEnabled,
    'keepScreenOn': keepScreenOn,
    'hidePlayerHandle': hidePlayerHandle,
    'showLyricPreview': showLyricPreview,
    'hideCategoryChips': hideCategoryChips,
    'speedDialEnabled': speedDialEnabled,
    'autoBackupInterval': autoBackupInterval.name,
    'lastAutoBackupMs': lastAutoBackupMs,
    'playbackSpeed': playbackSpeed,
    'skipSilence': skipSilence,
    'playbackPitch': playbackPitch,
    'crossfadeSeconds': crossfadeSeconds,
    'equalizerEnabled': equalizerEnabled,
    'equalizerPreset': equalizerPreset,
    'equalizerBandGainsDb': equalizerBandGainsDb,
    'roomRelayUrl': roomRelayUrl,
    'homeSections': homeSections.map((section) => section.toJson()).toList(),
  };

  MeusicSettings copyWith({
    AudioQuality? wifiQuality,
    AudioQuality? mobileQuality,
    AppThemeMode? themeMode,
    PlayerBackgroundStyle? backgroundStyle,
    bool? autoplayEnabled,
    bool? glassEnabled,
    bool? reducedMotion,
    bool? listeningHistoryEnabled,
    bool? loudnessNormalization,
    bool? hapticsEnabled,
    bool? keepScreenOn,
    bool? hidePlayerHandle,
    bool? showLyricPreview,
    bool? hideCategoryChips,
    bool? speedDialEnabled,
    BackupInterval? autoBackupInterval,
    Object? lastAutoBackupMs = _unchanged,
    double? playbackSpeed,
    bool? skipSilence,
    double? playbackPitch,
    int? crossfadeSeconds,
    bool? equalizerEnabled,
    String? equalizerPreset,
    Iterable<double>? equalizerBandGainsDb,
    String? roomRelayUrl,
    Iterable<HomeSectionPref>? homeSections,
  }) => MeusicSettings(
    wifiQuality: wifiQuality ?? this.wifiQuality,
    mobileQuality: mobileQuality ?? this.mobileQuality,
    themeMode: themeMode ?? this.themeMode,
    backgroundStyle: backgroundStyle ?? this.backgroundStyle,
    autoplayEnabled: autoplayEnabled ?? this.autoplayEnabled,
    glassEnabled: glassEnabled ?? this.glassEnabled,
    reducedMotion: reducedMotion ?? this.reducedMotion,
    listeningHistoryEnabled:
        listeningHistoryEnabled ?? this.listeningHistoryEnabled,
    loudnessNormalization: loudnessNormalization ?? this.loudnessNormalization,
    hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
    keepScreenOn: keepScreenOn ?? this.keepScreenOn,
    hidePlayerHandle: hidePlayerHandle ?? this.hidePlayerHandle,
    showLyricPreview: showLyricPreview ?? this.showLyricPreview,
    hideCategoryChips: hideCategoryChips ?? this.hideCategoryChips,
    speedDialEnabled: speedDialEnabled ?? this.speedDialEnabled,
    autoBackupInterval: autoBackupInterval ?? this.autoBackupInterval,
    lastAutoBackupMs: identical(lastAutoBackupMs, _unchanged)
        ? this.lastAutoBackupMs
        : lastAutoBackupMs as int?,
    playbackSpeed: playbackSpeed ?? this.playbackSpeed,
    skipSilence: skipSilence ?? this.skipSilence,
    playbackPitch: playbackPitch ?? this.playbackPitch,
    crossfadeSeconds: crossfadeSeconds ?? this.crossfadeSeconds,
    equalizerEnabled: equalizerEnabled ?? this.equalizerEnabled,
    equalizerPreset: equalizerPreset ?? this.equalizerPreset,
    equalizerBandGainsDb: equalizerBandGainsDb ?? this.equalizerBandGainsDb,
    roomRelayUrl: roomRelayUrl ?? this.roomRelayUrl,
    homeSections: homeSections ?? this.homeSections,
  );
}
