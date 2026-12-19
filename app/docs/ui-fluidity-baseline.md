# UI fluidity baseline (pre-refactor)

Recorded before the library shell / narrow-rebuild pass. Use DevTools Timeline in **profile** mode.

## Interaction-first contract

Policy lives in [`.cursor/rules/interaction-first-loading.mdc`](../.cursor/rules/interaction-first-loading.mdc) (always apply). Priority: **chrome → wait transition → content → secondary UI → theme**.

| Helper | Location |
|--------|----------|
| `afterSelectionTransition` / `afterPaintThenIdle` / `yieldToMain` | `desktop-flutter/lib/catalog/library_ui_scheduler.dart` |
| `SelectionContentGate` | `desktop-flutter/lib/catalog/selection_content_gate.dart` |
| Pause / idle | `interaction_pause_controller.dart`, `library_user_priority_gate.dart` |
| Motion timings | `desktop-flutter/lib/navigation/library_motion.dart` |

Do not invent one-off timers for selection waits. Silent polls must never flip full-page `_loading`. Poster accent sampling runs only after paint + idle.

## Known choke points (pre-fix)

- [`library_home_screen.dart`](../desktop-flutter/lib/screens/library_home_screen.dart) ~9.4k lines; ~116 `setState` on one `State`
- `_queueSyncPanelPublish()` called from `build()` every rebuild
- `_deferSetState(() {})` on tab change — empty full-tree rebuild
- Catalog SSE + status poll can trigger root `setState`
- TV hub episode grid: shrinkWrap builds all tiles
- Starfield: 520 stars @ 60fps; hover on posters triggers repaint

## Measurement procedure

See [`scripts/verify-ui-fluidity-checklist.md`](../scripts/verify-ui-fluidity-checklist.md).

| Scenario | Pre-fix observation |
|----------|---------------------|
| Drawer open/close | Hitch likely — starfield swap + parent rebuild scope |
| Tab switch | Full shell rebuild on `_onTabChanged` |
| Movies scroll | Generally OK; poll spikes possible |
| TV hub | Season switch may rebuild all episode tiles |

## Post-refactor (fluidity pass)

| Scenario | After-fix behavior |
|----------|-------------------|
| Drawer open/close | `LibraryShell` isolates starfield/TickerMode; budget set before animation |
| Tab switch | No empty `_deferSetState`; `deferAfterTabAnimation` for side-effects; tab modules + `KeepAliveTab` |
| Catalog status poll | `LibraryCatalogSyncService` — `LibraryStatusController.applyStatus` only; no shell `setState` |
| Loading chrome | `ListenableBuilder` on `LibraryCatalogSyncController` |
| Search filter | `ValueNotifier` + per-tab `ListenableBuilder` (no root rebuild) |
| TV hub episodes | `SliverGrid` + `RepaintBoundary` + per-tile progress listeners |
| Continue Watching | `ListenableBuilder` on `PlaybackProgressRepository` |
| Poster prefetch | `LibraryPosterPrefetchController` — deferred after scroll end |

Re-run checklist on NAS; user sign-off required per `scripts/verify-ui-fluidity-checklist.md`.
