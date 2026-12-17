<img src="assets/icon.svg" width="64" height="64" alt="">

# Meusic

**Me & U & Music.** An Apple Music-inspired Android music streaming app built with Flutter (`com.meusic.app`) for YouTube Music and local on-device audio.

## Features

- **YouTube Music Streaming & Discovery**: Home feed with category filter chips and a 3-row Speed Dial grid, Explore with shuffled moods/genres and pull-to-refresh, Search with suggestions and categorized results, multi-artist navigation, playlist suggestions, and adaptive stream resolution with mid-track starvation recovery.
- **Expandable Player & Queue**: 1:1 swipe-up/swipe-down interactive player sheet synced between the MiniPlayer and Now Playing screen, swipe-anywhere dismiss, artwork swipe-to-skip, live lyrics preview pill, redesigned Queue with Shuffle/Repeat badges, and optional keep-screen-on and player handle preferences.
- **Synced Lyrics**: Word-by-word and line-by-line synced lyrics (LRCLIB, InnerTube, TTML, and LRC) with RTL support and duet prefix cleanup.
- **Library, Downloads & Local Audio**: Favorites, custom playlists, offline downloads, and on-device audio via the Android MediaStore bridge (`com.meusic.app/local_audio`), plus versioned local JSON backup and restore.
- **YouTube Account & Open by Link**: Official Google Sign-In (`google_sign_in`) with YouTube Data API v3 read-only library/playlist access, plus direct URL/link opening.
- **Me & U Listening Rooms**: Shared listening rooms over WebSockets.
- **Background Playback**: Android media notification and lock-screen controls powered by `just_audio` and `audio_service`.

## Tech Stack & Project Layout

- **Framework & SDK**: Flutter `>=3.50.0`, Dart `^3.14.0`
- **Android**: `compileSdk 36`, `targetSdk 36`, `minSdk 26` (Android 8.0+), Java 17
- **Architecture & Packages**: Riverpod 3 (`flutter_riverpod`), `go_router`, `sqflite`, `dio`, `just_audio`, `audio_service`, `youtube_explode_dart`, `google_sign_in`, `web_socket_channel`

```text
lib/
  core/        # Shared constants, theme, and utilities
  data/        # Models, InnerTube/streaming, YouTube API, auth, SQLite, lyrics, rooms, backup
  audio/       # Audio handler, queue reducer, and stream starvation recovery
  providers/   # Riverpod providers
  ui/          # Components, expandable player (Now Playing, Lyrics, Queue), screens, shell
android/app/src/main/kotlin/com/meusic/app/
               # Android MainActivity and MediaStore local audio bridge (LocalAudioPlugin.kt)
test/          # Unit and widget tests
```

## Getting Started

1. Make sure Flutter 3.50+ (Dart 3.14+), Android SDK 36, and Java 17+ are installed.
2. Fetch dependencies, verify, and run on an Android device or emulator:

```sh
flutter pub get
flutter analyze
flutter test
flutter run
```

### Optional: Google Sign-In (YouTube Account Library)

To enable signing in with Google for read-only YouTube library/playlist access:

1. Enable the **YouTube Data API v3** in your Google Cloud project.
2. Create an **Android OAuth client ID** in Google Cloud Console using package name `com.meusic.app` and your signing certificate's SHA-1 fingerprint.
