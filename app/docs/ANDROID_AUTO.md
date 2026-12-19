# Android Auto (music) — Desktop Head Unit checklist

Home Cinema exposes a **music** MediaBrowserService for Android Auto. Video/TV/movies stay on the phone UI (Google does not allow normal third-party video on the head unit).

## Prerequisites

1. Build a **dev client / release APK** with the `withAndroidAutoMedia` Expo plugin applied (not Expo Go).
2. Phone signed in (JWT) against LAN or `https://cinema.example.com`.
3. Open the Music tab once so the Auto browse tree can sync artists/albums/tracks.
4. Install [Desktop Head Unit (DHU)](https://developer.android.com/training/cars/testing) from the Android SDK extras.

## DHU steps

```bash
# USB debugging on; app installed
adb forward tcp:5277 tcp:5277
$HOME/Android/Sdk/extras/google/auto/desktop-head-unit
```

1. In DHU, open **Media** and select **Home Cinema**.
2. Browse: **Now Playing**, **Queue**, **Recent**, **Artists → Albums → Tracks**.
3. Play a track; confirm transport: play / pause / next / prev / scrub.
4. Lock the phone screen; confirm session metadata + artwork URI still update.
5. Voice (stretch): “Play \<artist\>” → `onPlayFromSearch` hits music catalog search.

## Transport notes

- Prefer in-process `HomeCinemaMediaCommand` events while RN is alive (no Activity required).
- Cold start falls back to `homecinema://auto/…` deep links.
- Artwork uses HTTPS poster URLs with `access_token` query (Image / Auto cannot set Bearer headers).

## Negative checks

- Expired JWT → re-login; Auto browse sync fails until authenticated again.
- Cast still uses LAN `CAST_PLAYBACK_BASE_URL` (unchanged).
