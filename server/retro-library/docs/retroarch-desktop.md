# RetroArch desktop setup

Use **RetroArch** as the desktop runtime (BIOS, cores, UI). The NAS **retro-library** service hosts ROMs; this guide covers syncing large files locally.

## Overview

| ROM size | Where to play |
|----------|----------------|
| Small (under `ROM_STREAM_THRESHOLD_BYTES`, default 32 MB) | Browser at `http://nas:8787/retro/` |
| Large (ISOs, etc.) | Sync to desktop, open in RetroArch |

## 1. Install RetroArch

Install RetroArch on your desktop (Linux/Windows/macOS) from [libretro.com](https://www.libretro.com/).

## 2. BIOS / system files (local only)

Place BIOS dumps in RetroArch’s **system** directory (Settings → Directory → System/BIOS):

| Platform | Common filename |
|----------|-----------------|
| Game Boy | `gb_bios.bin` |
| GBA | `gba_bios.bin` |
| PS1 | `scph1001.bin` |

For **in-browser play only**, you may also put firmware in `/mnt/media/movies-extra/ROM/_bios/` on the NAS (served at `/api/retro/bios`).

## 3. Content directory

Point RetroArch’s **content** (ROM) directory to where `retro-sync` downloads:

```text
~/RetroArch/ROMs/
  PS2/
    game.iso
  PS1/
    ...
```

Settings → Directory → File Browser → point at `~/RetroArch/ROMs`, or add that path as a playlist scan directory.

## 4. Sync large ROMs from the NAS

```bash
# Default: only delivery=download ROMs
./retro-library/scripts/retro-sync \
  --server http://nas.example:8790/api/retro \
  --dest ~/RetroArch/ROMs

# PS2 only
./retro-library/scripts/retro-sync \
  --server http://nas.example:8787/api/retro \
  --dest ~/RetroArch/ROMs \
  --platform PS2

# Preview
./retro-library/scripts/retro-sync --dry-run --dest ~/RetroArch/ROMs

# Single title
./retro-library/scripts/retro-sync --id afe0274cb0ec24ea --dest ~/RetroArch/ROMs
```

Downloads are **resumable** (HTTP Range). Re-run the script to pick up new ROMs or retry interrupted transfers.

## 5. Play

1. Run `retro-sync` (or cron it).
2. Open RetroArch → Load Content → browse `~/RetroArch/ROMs/{platform}/`.
3. Select the core when prompted (e.g. PCSX2 for PS2 — use a standalone core if not bundled).

## Environment

Set once in your shell profile:

```bash
export RETRO_LIBRARY_URL=http://nas.example:8787/api/retro
```

Then: `retro-sync --dest ~/RetroArch/ROMs` (script reads `RETRO_LIBRARY_URL` as `--server` default).

## Web library

Browse and play small ROMs: **http://nas.example:8787/retro/**

Large titles show **RetroArch sync** — use this sync script, not the browser Play button.
