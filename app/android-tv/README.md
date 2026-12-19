# Android TV / Google TV

> Product context: [docs/CURRENT_APP_STATE.md](../docs/CURRENT_APP_STATE.md). This folder is a stub — use `tv-flutter/`.

**Recommended:** native Flutter app in [`../tv-flutter/`](../tv-flutter/).

```bash
cd tv-flutter
flutter pub get
flutter run          # device or Android TV emulator
flutter build apk --release
```

Requires **Java 17–24** for Android builds (`JAVA_HOME`). See [tv-flutter/README.md](../tv-flutter/README.md).

The TV app talks directly to `GET /api/library/*` on your Home Cinema server — no Cast, no desktop sender.

## Legacy: WebView shell

For a minimal wrapper around a web URL, see the Kotlin snippet below (superseded by `tv-flutter`).

```kotlin
// MainActivity.kt — loads server in WebView (no native browse UI)
webView.loadUrl("http://nas.example:8787")
```

## Cast (optional)

Cast from the **desktop** app remains available via Play on TV. The TV Flutter app does not use Cast.
