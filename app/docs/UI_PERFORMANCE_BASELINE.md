# UI performance baseline (code analysis)

Profiling gate: Flutter DevTools Performance — UI frames should stay **≤ 33ms** during tab switches, grid scroll, and route pushes.

## Top rebuild offenders (pre-fix)

| Rank | Trigger | Impact |
|------|---------|--------|
| 1 | `_schedulePosterPrefetch()` → `setState` after disk prefetch | Rebuilds entire `LibraryHomeScreen` (~6k lines) during/after scroll |
| 2 | Search `onChanged` → immediate `setState` | Rebuilds all `TabBarView` children on every keystroke |
| 3 | Monolithic `setState` on catalog status poll / SSE | Rebuilds movies/TV/music grids together |
| 4 | `ValueListenableBuilder` wrapping full music grids | Full music UI rebuild on any errored-track change |
| 5 | `_filteredForTab` / `_byCategory` O(n) per build | ~9k catalog rows filtered/sorted on each parent rebuild |

## Surfaces with jank (user-reported)

- Library tab switches
- Push to detail / artist / player
- Poster grid scrolling

## Fixes shipped (see git history after performance plan)

- Poster prefetch bumps `PosterDiskCache.revision` only (no home-screen `setState`)
- Debounced search + per-category filter cache
- `RepaintBoundary` on grid tiles; scroll-end prefetch throttle
- Lighter fade routes for detail/artist/player
- Deferred `LibraryPlayerScreen._loadMeta` until after first frame
- `ListView.builder` for expanded album tracks
- Tab `AutomaticKeepAliveClientMixin` wrappers

## Catalog scale (client)

Silent sync prefers **`libraryCatalogChangesSince`** (partial merge via `mergeCatalogChangesIntoSnapshot`) then **`libraryCatalogDeltaSince`**, avoiding full-catalog JSON when the server revision advances. Future: cold-start paging via `libraryCatalogPage` when the server exposes letter/category filters.

1. DevTools → Performance → record 10s grid scroll: no spikes tied to prefetch completion.
2. Repaint Rainbow: tiles repaint individually, not whole grid on scroll.
3. Tab Movies → Music: stable frame times without movie grid rebuild spikes.
