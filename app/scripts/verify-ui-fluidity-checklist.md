# UI fluidity verification checklist

Run against a **NAS-connected** desktop build (`HOMECINEMA_BASE_URL` in `.env`).

## Prerequisites

1. NAS server up: `curl -sfS http://nas.example:8787/api/health | jq .ok`
2. App: `npm run desktop:native` (profile mode for DevTools: see `scripts/profile-flutter-library.sh`)
3. Flutter DevTools → Performance → Timeline recording

## DevTools quantitative targets (profile, 1920×1080)

| Interaction | Target |
|-------------|--------|
| Drawer open/close | No frames >16ms during animation; 0 layout exceptions |
| Tab switch (any) | Shell build <8ms avg; heavy work after animation |
| Movies grid fling (3s) | Jank frames <5% |
| TV hub open + season tab | First paint <300ms; no visible freeze |
| Sync panel pause toggle | Icon same frame; no full-library flash |

## Manual UX checklist

- [ ] Open/close nav drawer 10× rapidly — no stutter, no stuck overlay
- [ ] Cycle all 7 nav sections — instant feel; content loads after nav
- [ ] Home search — typing smooth; no whole-screen flash
- [ ] Scroll Movies + TV grids — smooth; posters stream in
- [ ] Open Kevin/King hub — season chips + episode grid scroll smoothly
- [ ] Long-press Sync — Plex import; panel stays responsive
- [ ] Play episode → back — no 2s freeze
- [ ] Background catalog refresh — grids still scroll; sync panel updates

## Interaction-first scenarios

Policy: [`.cursor/rules/interaction-first-loading.mdc`](../.cursor/rules/interaction-first-loading.mdc). Chrome → wait transition → content → secondary → theme.

- [ ] **Tab switch** — section chrome updates immediately; heavy tab body work starts after tab animation (`deferAfterTabAnimation`)
- [ ] **Season chip** — chip highlight updates on tap; prior episodes stay dimmed while thumbs resolve; shell/season row stays tappable
- [ ] **Open catalog detail** — fade into title/chrome without opaque black gate when row has a title; poster accent arrives after paint+idle
- [ ] **Silent catalog sync** — incremental refresh does not flip full-page `_loading` / blank body
- [ ] **Music artist poll** — scrolling/interacting pauses 3s catalog poll; poll never blanks the screen
- [ ] **Movies letter bar** — letter selection highlights immediately; browse fetch waits for selection transition

## Regression

```bash
cd desktop-flutter && flutter test test/selection_content_gate_test.dart test/library_ui_scheduler_test.dart test/masked_content_host_test.dart
cd desktop-flutter && flutter test
npm run verify:jellyfin-watch-sync
```

## Baseline vs after

Compare to [`docs/ui-fluidity-baseline.md`](../docs/ui-fluidity-baseline.md).
