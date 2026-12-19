# Library UI performance baselines (profile build)

Capture these metrics in **profile mode** before/after performance work so improvements are provable.

## Setup

```bash
# Use the repo script (pinned Flutter SDK + Linux plugin patches for cmake 3.16).
./scripts/run-flutter-desktop.sh --profile

# Or manually after patching plugins on older cmake:
# bash scripts/patch-flutter-linux-plugins.sh
# cd desktop-flutter && flutter run --profile -d linux
```

Open DevTools → **Performance** → enable **Performance overlay** (or `flutter run --profile --trace-skia`).

Use a library with a representative catalog size (large NAS library or saved catalog with thousands of titles).

## Scenarios (record p95 frame time + worst frame)

| Scenario | Steps | Pass target (post Phase 1) |
|----------|--------|----------------------------|
| Sidebar open | Menu → open drawer → select **TV** (3rd row) | Drawer animates without multi-frame hitch; tab visible next frame |
| Tab switch | Movies → TV → Music without drawer | No root rebuild storm; p95 &lt; ~16 ms idle |
| Grid fling | Movies grid: fast fling 3 s | Smooth scroll; starfield in **Reduced** mode during scroll |
| During scan | Trigger **Refresh TV** while scrolling Movies | Sync panel active; grid remains scrollable; status poll does not rebuild grids |
| Cold start | Quit app → launch → first tab switch | Time-to-first-poster and time-to-interactive tab noted |

## Sync panel checks

1. Collapsed idle: `LAN · library` footer + pause/sync/refresh controls.
2. Active job: left accent stripe + spinner; tap expands detail once.
3. **×** dismisses detail strip; spinner and controls remain until job completes.
4. No duplicate label/detail lines (e.g. one “Probing video resolution…” line only).

## Notes

- Daily `flutter run` **debug** builds are slower than profile; do not use debug-only frame times for fluidity decisions.
- Starfield **Reduced** (15 fps) during scroll/drawer; **Full** (60 fps) when idle on Home/browse.
- Status poll updates `LibraryStatusController` only; sync panel uses scoped `ListenableBuilder`.

## Template (fill per run)

```
Date:
Build: profile linux
Library item count:

Sidebar → TV:     p95 ___ ms, worst ___ ms
Tab switch:       p95 ___ ms, worst ___ ms
Grid fling 3s:    p95 ___ ms, worst ___ ms
During TV refresh: p95 ___ ms, worst ___ ms
Cold start TTI:   ___ s
```
