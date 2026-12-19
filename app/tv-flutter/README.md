# Home Cinema — Google TV

> Product context: [docs/CURRENT_APP_STATE.md](../docs/CURRENT_APP_STATE.md). TV MVP (D-pad browse + HTTP remux; no Cast). Soft Stack desktop is separate (`desktop-flutter/`).

Native Flutter app for Google TV / Android TV. Browses your library and plays video from the Home Cinema server (no Cast required).

## Setup

1. Install Flutter with Android SDK.
2. **Java 17–24** for Gradle (Java 25 is not supported yet). Example:
   ```bash
   sudo apt install openjdk-17-jdk
   export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
   ```
3. `cd tv-flutter && flutter pub get`
4. Connect a Google TV device or start an Android TV emulator.
5. `flutter run` or `flutter build apk --release`

On first launch, enter your server URL (e.g. `http://nas.example:8787`).

## Sideload release APK

```bash
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64   # if needed
flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

## Features (MVP)

- Continue Watching
- TV Shows and Movies browse
- Episode grid for TV hubs
- HTTP playback with server `remux=1` for MKV
- Watch progress sync
- Up next countdown for TV episodes

## Server

Uses existing `/api/library/*` endpoints. No Cast, no receiver page, no desktop app required for playback.

## Project layout

```
lib/
  api/tv_client.dart       # REST client
  catalog/playback_remux.dart
  playback/tv_episode.dart
  screens/                 # setup, home, browse, episodes, player
  widgets/                 # D-pad focus tiles, posters
```
