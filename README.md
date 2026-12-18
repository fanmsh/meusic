<div align="center">
  <img src="docs/assets/meusic_logo.png" width="128" height="128" alt="Meusic App Logo">

  <h1>Meusic</h1>

  <p><strong>Me &amp; U &amp; Music.</strong><br>
  An Apple Music-inspired Android music streaming app built with Flutter for YouTube Music and local on-device audio.</p>

  <p>
    <img src="https://img.shields.io/badge/Android-8.0%2B%20(API%2026--36)-FA243C?style=for-the-badge&logo=android&logoColor=white" alt="Android 8.0+">
    <img src="https://img.shields.io/badge/Flutter-%3E%3D3.50-02569B?style=for-the-badge&logo=flutter&logoColor=white" alt="Flutter 3.50+">
    <img src="https://img.shields.io/badge/Dart-%5E3.14-0175C2?style=for-the-badge&logo=dart&logoColor=white" alt="Dart 3.14">
    <img src="https://img.shields.io/badge/Tests-134%20passing-2EA44F?style=for-the-badge" alt="134 Tests Passing">
    <img src="https://img.shields.io/badge/Target-Android%20Phone-1C1C22?style=for-the-badge" alt="Android Phone">
  </p>

  <p>
    <a href="#features">Features</a> •
    <a href="#playback-engine">Playback Engine</a> •
    <a href="#architecture">Architecture</a> •
    <a href="#getting-started">Getting Started</a> •
    <a href="#privacy--security">Privacy &amp; Security</a> •
    <a href="#special-thanks">Special Thanks</a>
  </p>

  <br>
  <img src="docs/assets/meusic_banner.png" width="100%" alt="Meusic Soundwave Banner">
</div>

---

## Features

| Area | Highlights |
| --- | --- |
| **Discovery & Streaming** | YouTube Music Home feed with category filter chips and 3-row **Speed Dial**, shuffled **Explore** moods/genres/charts, Search with live suggestions & category tabs, multi-artist/album/playlist navigation, Autoplay radio, and adaptive stream resolution with mid-track starvation recovery. |
| **Expandable Player & Queue** | 1:1 gesture-synced **MiniPlayer ↔ Now Playing** sheet, **Dynamic Mesh** / **Ambient Wash** / **Minimal Dark** backgrounds, artwork swipe-to-skip, live lyric preview pill, Up Next queue with Shuffle/Repeat badges, and customizable player handle/keep-screen-on options. |
| **Synced Lyrics** | Word-by-word and line-by-line synced lyrics via **LRCLIB**, **InnerTube**, **TTML**, and **LRC** parsers with RTL layout support, manual offset controls, and duet prefix cleanup. |
| **YouTube Music Sign-In** | In-app WebView authentication (`YtMusicLoginActivity`) with Android Keystore-encrypted session storage, `SAPISIDHASH` InnerTube request signing, **Brand Account / Switch Channel** support, and direct link resolution — no Google Cloud OAuth project required. |
| **Library, Offline & Local Audio** | Favorites, custom playlists, offline downloads, Android MediaStore local music scanning (`LocalAudioPlugin`), listening stats, and versioned local JSON backup & restore (manual or daily/weekly automatic snapshots). |
| **Me & U Listening Rooms** | Shared real-time listening rooms over WebSockets (via your own configurable WebSocket relay) with host controls, guest join approvals, queue synchronization, and playback drift correction. |

---

## Playback Engine

Powered by `MeusicAudioHandler` (`just_audio` + `audio_service` + `audio_session`), playback is tailored for Android phones:

- **Dual-Player Equal-Power Crossfade (`0–12s`)**: Maintains paired active and standby players with pre-resolved lookahead leases and smooth `sin` / `cos` equal-power gain curves, canceling cleanly on manual seek, pause, stop, or queue edits and automatically disabled for `Repeat One`.
- **Hardware Multi-Band Equalizer + Presets**: Per-player `AndroidEqualizer` pipelines with log-frequency interpolation across **11 presets** (`Flat`, `Bass Boost`, `Pop`, `Rock`, `Jazz`, `Classical`, `Vocal`, `Electronic`, `Acoustic`, `Hip-Hop`, `Custom`), custom vertical band faders on `/settings/equalizer`, and a native launcher for Android's **System Equalizer** (`AudioEffect.ACTION_DISPLAY_AUDIO_EFFECT_CONTROL_PANEL`).
- **Speed & Pitch Control (`0.50×–2.00×`)**: Independent playback speed and pitch shifting synchronized across both players.
- **Skip Silence & Loudness Normalization**: Real-time silence trimming and per-lease loudness gain normalization.
- **Upgraded Sleep Timer (`5m–12h`)**: 5-minute preset/stepper increments up to 12 hours (`720m`), **End of Track** mode, and a smooth **30-second fade-out** before pausing.

---

## Architecture

- **Framework**: Flutter `>=3.50.0` · Dart `^3.14.0`
- **Android SDK**: `compileSdk 36` · `targetSdk 36` · `minSdk 26` (Android 8.0+) · Java 17
- **State, Routing & Data**: `flutter_riverpod`, `go_router`, `sqflite`, `dio`, `just_audio`, `audio_service`, `audio_session`, `youtube_explode_dart`, `web_socket_channel`, `shared_preferences`, `permission_handler`, `cached_network_image`, `share_plus`

```text
lib/
  app.dart / main.dart   # App entry point, theming, and global overlays
  audio/                 # Dual-player MeusicAudioHandler, QueueReducer, starvation detector
  core/                  # Constants, brand assets, themes, audio effect presets/utilities
  data/                  # InnerTube API, WebView auth, SQLite, lyrics, backups, Me & U rooms
  providers/             # Riverpod 3 controllers and reactive playback/catalog providers
  ui/                    # Expandable Now Playing, Equalizer, Library, Search, Settings, Shell
android/app/src/main/kotlin/com/meusic/app/
  MainActivity.kt        # Window flags & Android System Equalizer MethodChannel bridge
  LocalAudioPlugin.kt    # Android MediaStore local music query plugin
  YtMusicAuthPlugin.kt   # Platform auth plugin & session lifecycle bridge
  YtMusicLoginActivity.kt# In-app WebView sign-in & cookie/account capture
  EncryptedSessionStore.kt
  BrowserSession.kt
test/                    # 134 unit & widget tests covering engine, parser, UI, and backups
```

---

## Getting Started

1. Ensure **Flutter 3.50+** (`Dart 3.14+`), **Android SDK 36**, and **Java 17+** are installed.
2. Fetch dependencies, verify static analysis and tests, and run or build for Android:

```sh
flutter pub get
flutter analyze
flutter test
flutter run
```

To build a debug APK:

```sh
flutter build apk --debug
```

---

## Privacy & Security

- **Encrypted Local Credentials**: Captured YouTube Music session cookies and metadata are stored locally using `EncryptedSessionStore` (Android Keystore-backed encryption, excluded from Android auto-backup).
- **Clean Sign-Out**: Signing out clears persisted session state and purges Google authentication cookies (`BrowserSession`).
- **Anonymous Background Metadata**: Background lyrics queries (`YouTubeMusicLyricsProvider` / `LRCLIB`) strip authentication cookies and authorization headers.
- **Secret-Free Backups**: JSON library exports and restores allowlist user preferences cleanly while omitting session secrets and expiring media URLs.

---

## Special Thanks

Meusic is built independently in Flutter, with appreciation for the open-source projects that inspired parts of its design and feature set:

- **[BitChord](https://github.com/kushagrasinghx/BitChord)** — Inspiration for the Apple Music-inspired mobile UX, Android WebView YouTube Music sign-in approach, and playback feature ideas.
- **[Limusic](https://github.com/SimoHypers/limusic)** — Inspiration for synchronized shared listening rooms (**Me & U**) and multi-provider synced lyrics workflows.
