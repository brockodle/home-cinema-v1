#!/usr/bin/env bash
# Smoke: libVLC VAAPI/X11 fills a drawable when DAR == sink size + scale=0.
# Uses a solid-color 1920×1080 clip (no testsrc borders) and asserts ≥98% fill.
set -euo pipefail
export GDK_BACKEND=x11
export LIBVA_DRIVER_NAME="${LIBVA_DRIVER_NAME:-radeonsi}"

CLIP="${1:-/tmp/hc_solid_fill.mp4}"
if [[ ! -f "$CLIP" ]]; then
  ffmpeg -y -f lavfi -i color=c=red:s=1920x1080:d=2 \
    -c:v libx264 -pix_fmt yuv420p "$CLIP" >/dev/null 2>&1
fi

python3 - "$CLIP" <<'PY'
import ctypes, ctypes.util, os, subprocess, sys, time
from ctypes import c_char_p, c_float, c_uint32, c_void_p

os.environ["GDK_BACKEND"] = "x11"
import gi
gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
gi.require_version("GdkX11", "3.0")
from gi.repository import Gdk, GdkX11, Gtk

Gdk.set_allowed_backends("x11")

libvlc = ctypes.CDLL(ctypes.util.find_library("vlc") or "libvlc.so.5")
libvlc.libvlc_new.restype = c_void_p
libvlc.libvlc_media_player_new.restype = c_void_p
libvlc.libvlc_media_new_path.restype = c_void_p
libvlc.libvlc_media_player_set_media.argtypes = [c_void_p, c_void_p]
libvlc.libvlc_media_player_set_xwindow.argtypes = [c_void_p, c_uint32]
libvlc.libvlc_video_set_scale.argtypes = [c_void_p, c_float]
libvlc.libvlc_video_set_aspect_ratio.argtypes = [c_void_p, c_char_p]
libvlc.libvlc_media_player_play.argtypes = [c_void_p]

WIN_W, WIN_H = 1280, 520

win = Gtk.Window(title="hc-fill-verify")
win.set_default_size(WIN_W, WIN_H)
da = Gtk.DrawingArea()
win.add(da)
win.show_all()
for _ in range(50):
    while Gtk.events_pending():
        Gtk.main_iteration_do(False)
    time.sleep(0.02)
    if da.get_window() is not None:
        break

xid = GdkX11.X11Window.get_xid(da.get_window())
argv = (c_char_p * 5)(
    b"vlc", b"--quiet", b"--avcodec-hw=vaapi", b"--autoscale", None
)
inst = libvlc.libvlc_new(4, argv)
assert inst, "libvlc_new failed"
mp = libvlc.libvlc_media_player_new(inst)
media = libvlc.libvlc_media_new_path(inst, sys.argv[1].encode())
libvlc.libvlc_media_player_set_media(mp, media)
libvlc.libvlc_media_player_set_xwindow(mp, c_uint32(xid))
libvlc.libvlc_media_player_play(mp)

t0 = time.time()
while time.time() - t0 < 1.0:
    while Gtk.events_pending():
        Gtk.main_iteration_do(False)
    time.sleep(0.05)

# Same contract as the Flutter X11 path: DAR == sink, scale to window.
libvlc.libvlc_video_set_aspect_ratio(mp, f"{WIN_W}:{WIN_H}".encode())
libvlc.libvlc_video_set_scale(mp, c_float(0.0))

t0 = time.time()
while time.time() - t0 < 2.0:
    while Gtk.events_pending():
        Gtk.main_iteration_do(False)
    time.sleep(0.05)

out = "/tmp/hc_fill_verify.png"
subprocess.run(["import", "-window", str(xid), out], check=True)

from PIL import Image

im = Image.open(out).convert("RGB")
w, h = im.size
px = im.load()

def is_red(x, y):
    r, g, b = px[x, y]
    return r > 150 and g < 80 and b < 80

ys = [
    y
    for y in range(h)
    if sum(1 for x in range(0, w, 3) if is_red(x, y)) > w / 25
]
xs = [
    x
    for x in range(w)
    if sum(1 for y in range(0, h, 3) if is_red(x, y)) > h / 25
]
ok = False
if ys and xs:
    cw, ch = xs[-1] - xs[0] + 1, ys[-1] - ys[0] + 1
    fw, fh = cw / w, ch / h
    print(f"window={w}x{h} red={cw}x{ch} frac={fw:.3f}x{fh:.3f}", flush=True)
    ok = fw >= 0.98 and fh >= 0.98
else:
    print(f"window={w}x{h} red=none", flush=True)

if not ok:
    print("FAIL: video did not fill X11 drawable (≥98% both axes)", flush=True)
    raise SystemExit(1)
print("OK: VLC aspect=sink + scale=0 fills drawable", flush=True)
os._exit(0)
PY
