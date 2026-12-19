#!/usr/bin/env bash
# Patch Linux Flutter plugins that declare cmake_minimum_required(VERSION 3.20)
# while Ubuntu 20.04 / Debian bullseye ship cmake 3.16–3.18.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/scripts/flutter-sdk.sh"

if [[ "$(uname -s)" != "Linux" ]]; then
  exit 0
fi

_pub_cache="${PUB_CACHE:-$HOME/.pub-cache}"
_patch_cmake_min() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  if grep -q 'cmake_minimum_required(VERSION 3.20)' "$file"; then
    sed -i 's/cmake_minimum_required(VERSION 3.20)/cmake_minimum_required(VERSION 3.13)/' "$file"
    echo "patched $(basename "$(dirname "$(dirname "$file")")") linux/CMakeLists.txt (cmake 3.13 minimum)" >&2
  fi
}

while IFS= read -r -d '' cmake_file; do
  _patch_cmake_min "$cmake_file"
done < <(find "$_pub_cache/hosted/pub.dev" -path '*/gamepads_linux-*/linux/CMakeLists.txt' -print0 2>/dev/null)

# Ephemeral plugin symlink copy (if build dir already exists).
while IFS= read -r -d '' cmake_file; do
  _patch_cmake_min "$cmake_file"
done < <(find "$ROOT/desktop-flutter" -path '*/.plugin_symlinks/gamepads_linux/linux/CMakeLists.txt' -print0 2>/dev/null)

# dart_vlc 0.4.0 drops commandlineArguments — restore argv into libvlc_new.
# Do NOT force --codec=avcodec here: that soft-decodes H.264 for *video* players
# (av:h264:df* threads, ~100% CPU). Music passes --codec=avcodec from Dart only.
_patch_dart_vlc_pcm_argv() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  python3 - "$file" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
new = """    // HOMECINEMA: pass commandlineArguments into libvlc_new
    // argv[0] must be a program name. Do not force --codec=avcodec — that
    // collapses video FPS (software H.264). Music opts in from Dart.
    if (args.empty() || args.front().rfind("--", 0) == 0) {
      args.insert(args.begin(), "homecinema");
    }
    g_players->Create(
        id, std::move(std::make_unique<Player>(args)));"""
# Prior HOMECINEMA patches that forced --codec=avcodec on every player.
old_force_codec = """    // HOMECINEMA: pass commandlineArguments into libvlc_new
    if (args.empty() || args.front().rfind("--", 0) == 0) {
      args.insert(args.begin(), "homecinema");
    }
    bool has_codec = false;
    for (const auto& a : args) {
      if (a.rfind("--codec=", 0) == 0 || a == "--codec") {
        has_codec = true;
        break;
      }
    }
    if (!has_codec) {
      args.emplace_back("--codec=avcodec");
    }
    g_players->Create(
        id, std::move(std::make_unique<Player>(args)));"""
old_verbose = """    // HOMECINEMA: pass commandlineArguments into libvlc_new
    // argv[0] must be a program name. Force --codec=avcodec so DTS/AC3 decode
    // to PCM (Pulse IEC958 has no bitstream passthrough entity).
    if (args.empty() || args.front().rfind("--", 0) == 0) {
      args.insert(args.begin(), "homecinema");
    }
    bool has_codec = false;
    for (const auto& a : args) {
      if (a.rfind("--codec=", 0) == 0 || a == "--codec") {
        has_codec = true;
        break;
      }
    }
    if (!has_codec) {
      args.emplace_back("--codec=avcodec");
    }
    g_players->Create(
        id, std::move(std::make_unique<Player>(args)));"""
old_pass = """    // HOMECINEMA: pass commandlineArguments into libvlc_new
    g_players->Create(
        id, std::move(std::make_unique<Player>(args)));"""
upstream = """    g_players->Create(
        id, std::move(std::make_unique<Player>(std::vector<std::string>{})));"""
if new in text:
    sys.exit(0)
for old in (old_force_codec, old_verbose, old_pass, upstream):
    if old in text:
        path.write_text(text.replace(old, new, 1))
        print(f"patched dart_vlc argv (no forced avcodec) in {path}", file=sys.stderr)
        sys.exit(0)
print(f"warning: dart_vlc PlayerCreate not patched ({path})", file=sys.stderr)
sys.exit(1)
PY
}

while IFS= read -r -d '' api_cc; do
  _patch_dart_vlc_pcm_argv "$api_cc"
done < <(find "$_pub_cache/hosted/pub.dev" -path '*/dart_vlc-*/core/api/api.cc' -print0 2>/dev/null)

while IFS= read -r -d '' api_cc; do
  _patch_dart_vlc_pcm_argv "$api_cc"
done < <(find "$ROOT/desktop-flutter" -path '*/.plugin_symlinks/dart_vlc/core/api/api.cc' -print0 2>/dev/null)

# Linux: SetHWND must clear RGBA memory callbacks and use setXwindow so VAAPI works.
_patch_dart_vlc_linux_xwindow() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  python3 - "$file" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
new = """void Player::SetHWND(int64_t hwnd) {
#if defined(_WIN32)
  vlc_media_player_.setHwnd(reinterpret_cast<void*>(hwnd));
#elif defined(__linux__)
  // HOMECINEMA: drop CPU RGBA callbacks so libVLC can use native X11 vout + VAAPI.
  libvlc_video_set_callbacks(vlc_media_player_, nullptr, nullptr, nullptr,
                             nullptr);
  libvlc_video_set_format_callbacks(vlc_media_player_, nullptr, nullptr);
  vlc_media_player_.setXwindow(static_cast<uint32_t>(hwnd));
#else
  vlc_media_player_.setHwnd(reinterpret_cast<void*>(hwnd));
#endif
}"""
# Current/previous HOMECINEMA attempts + upstream.
old_variants = [
"""void Player::SetHWND(int64_t hwnd) {
  vlc_media_player_.setHwnd(reinterpret_cast<void*>(hwnd));
}""",
"""void Player::SetHWND(int64_t hwnd) {
#if defined(_WIN32)
  vlc_media_player_.setHwnd(reinterpret_cast<void*>(hwnd));
#elif defined(__linux__)
  // HOMECINEMA: drop CPU RGBA callbacks so libVLC can use native X11 vout + VAAPI.
  vlc_media_player_.setVideoCallbacks(nullptr, nullptr, nullptr);
  vlc_media_player_.setVideoFormatCallbacks(nullptr, nullptr);
  vlc_media_player_.setXwindow(static_cast<uint32_t>(hwnd));
#else
  vlc_media_player_.setHwnd(reinterpret_cast<void*>(hwnd));
#endif
}""",
]
if new in text:
    sys.exit(0)
for old in old_variants:
    if old in text:
        path.write_text(text.replace(old, new, 1))
        print(f"patched dart_vlc SetHWND → setXwindow in {path}", file=sys.stderr)
        sys.exit(0)
print(f"warning: dart_vlc SetHWND not patched ({path})", file=sys.stderr)
sys.exit(1)
PY
}

while IFS= read -r -d '' player_cc; do
  _patch_dart_vlc_linux_xwindow "$player_cc"
done < <(find "$_pub_cache/hosted/pub.dev" -path '*/dart_vlc-*/core/player/player.cc' -print0 2>/dev/null)

while IFS= read -r -d '' player_cc; do
  _patch_dart_vlc_linux_xwindow "$player_cc"
done < <(find "$ROOT/desktop-flutter" -path '*/.plugin_symlinks/dart_vlc/core/player/player.cc' -print0 2>/dev/null)

# Linux: expose get_size / crop_border / aspect_ratio for X11 VAAPI path (no RGBA dims).
_patch_dart_vlc_player_crop_api() {
  local header="$1"
  local source="$2"
  [[ -f "$header" && -f "$source" ]] || return 0
  if ! grep -q 'GetVideoSize' "$header"; then
    python3 - "$header" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
needle = "  void SetHWND(int64_t hwnd);\n"
insert = needle + """
  // HOMECINEMA: size/crop/aspect/scale for native X11 vout (RGBA callbacks cleared).
  bool GetVideoSize(uint32_t* width, uint32_t* height);
  void SetCropBorder(uint32_t left, uint32_t right, uint32_t top, uint32_t bottom,
                     uint32_t coded_w = 0, uint32_t coded_h = 0);
  void SetAspectRatio(const std::string& aspect);
  // 0 = scale to drawable (required for VAAPI/X11; default can leave 1:1 postage stamp).
  void SetScale(float scale);
"""
if needle not in text:
    sys.exit(1)
path.write_text(text.replace(needle, insert, 1))
print(f"patched dart_vlc Player crop API header in {path}", file=sys.stderr)
PY
  fi
  # Ensure SetScale exists even if GetVideoSize was patched in an older run.
  if ! grep -q 'void SetScale' "$header"; then
    python3 - "$header" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
needle = "  void SetAspectRatio(const std::string& aspect);\n"
insert = needle + "  void SetScale(float scale);\n"
if needle in text and "void SetScale" not in text:
    path.write_text(text.replace(needle, insert, 1))
    print(f"patched dart_vlc Player SetScale header in {path}", file=sys.stderr)
PY
  fi
  if ! grep -q 'Player::GetVideoSize' "$source"; then
    python3 - "$source" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
marker = "void Player::SetHWND(int64_t hwnd)"
if marker not in text:
    sys.exit(1)
# Append helpers after SetHWND function block — find closing brace of SetHWND.
idx = text.find(marker)
if idx < 0:
    sys.exit(1)
# Find end of SetHWND by matching braces from first {
brace = text.find("{", idx)
depth = 0
end = brace
for i in range(brace, len(text)):
    if text[i] == "{":
        depth += 1
    elif text[i] == "}":
        depth -= 1
        if depth == 0:
            end = i + 1
            break
helpers = """

bool Player::GetVideoSize(uint32_t* width, uint32_t* height) {
  if (width == nullptr || height == nullptr) return false;
  unsigned w = 0, h = 0;
  if (libvlc_video_get_size(vlc_media_player_, 0, &w, &h) != 0) {
    *width = 0;
    *height = 0;
    return false;
  }
  *width = w;
  *height = h;
  return w > 0 && h > 0;
}

void Player::SetCropBorder(uint32_t left, uint32_t right, uint32_t top,
                           uint32_t bottom, uint32_t coded_w,
                           uint32_t coded_h) {
#if LIBVLC_VERSION_INT >= LIBVLC_VERSION(4, 0, 0, 0)
  vlc_media_player_.setCropBorder(left, right, top, bottom);
#else
  // LibVLC 3: crop via geometry \"WxH+X+Y\" (empty clears).
  if (left == 0 && right == 0 && top == 0 && bottom == 0) {
    vlc_media_player_.setCropGeometry(\"\");
    return;
  }
  // Prefer caller-provided coded size — libvlc_video_get_size often returns 0
  // early on the VAAPI/X11 path, which previously made crop a silent no-op.
  unsigned w = coded_w, h = coded_h;
  if (w == 0 || h == 0) {
    if (libvlc_video_get_size(vlc_media_player_, 0, &w, &h) != 0 || w == 0 ||
        h == 0) {
      return;
    }
  }
  if (left + right >= w || top + bottom >= h) {
    return;
  }
  const unsigned cw = w - left - right;
  const unsigned ch = h - top - bottom;
  char geom[64];
  std::snprintf(geom, sizeof(geom), \"%ux%u+%u+%u\", cw, ch, left, top);
  vlc_media_player_.setCropGeometry(geom);
#endif
  // Crop changes the source; force fit-to-window so VAAPI does not stay 1:1.
  vlc_media_player_.setScale(0.0f);
}

void Player::SetAspectRatio(const std::string& aspect) {
  vlc_media_player_.setAspectRatio(aspect);
}

void Player::SetScale(float scale) {
  vlc_media_player_.setScale(scale);
}
"""
path.write_text(text[:end] + helpers + text[end:])
print(f"patched dart_vlc Player crop API source in {path}", file=sys.stderr)
PY
  fi
  if ! grep -q 'Player::SetScale' "$source"; then
    python3 - "$source" <<'PY'
import pathlib, sys, re
path = pathlib.Path(sys.argv[1])
text = path.read_text()
if "Player::SetScale" in text:
    sys.exit(0)
helpers = """

void Player::SetScale(float scale) {
  vlc_media_player_.setScale(scale);
}
"""
# Prefer inserting after a complete SetAspectRatio body.
m = re.search(
    r"void Player::SetAspectRatio\(const std::string& aspect\) \{\n"
    r"  vlc_media_player_\.setAspectRatio\(aspect\);\n"
    r"\}\n",
    text,
)
if m:
    text = text[: m.end()] + helpers + text[m.end() :]
else:
    m2 = re.search(
        r"void Player::SetCropBorder[\s\S]*?\n\}\n",
        text,
    )
    if not m2:
        sys.exit(1)
    text = text[: m2.end()] + helpers + text[m2.end() :]
# Force scale after crop when SetCropBorder was patched earlier without it.
crop_end_marker = "  vlc_media_player_.setCropGeometry(geom);\n#endif\n}\n"
if crop_end_marker in text and "setScale(0.0f)" not in text:
    text = text.replace(
        crop_end_marker,
        "  vlc_media_player_.setCropGeometry(geom);\n#endif\n"
        "  vlc_media_player_.setScale(0.0f);\n}\n",
        1,
    )
path.write_text(text)
print(f"patched dart_vlc Player SetScale source in {path}", file=sys.stderr)
PY
  fi
}

_patch_dart_vlc_plugin_set_scale_method() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  if grep -q 'PlayerSetScale' "$file"; then
    return 0
  fi
  if ! grep -q 'PlayerSetAspectRatio' "$file"; then
    return 0
  fi
  python3 - "$file" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = '''  } else if (strcmp(method_name, "PlayerSetAspectRatio") == 0) {
    auto arguments = fl_method_call_get_args(method_call);
    int32_t player_id =
        fl_value_get_int(fl_value_lookup_string(arguments, "playerId"));
    auto aspect_v = fl_value_lookup_string(arguments, "aspect");
    std::string aspect;
    if (aspect_v != nullptr && fl_value_get_type(aspect_v) == FL_VALUE_TYPE_STRING) {
      aspect = fl_value_get_string(aspect_v);
    }
    auto player = g_players->Get(player_id);
    if (player != nullptr) {
      player->SetAspectRatio(aspect);
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else if (strcmp(method_name, "PlayersReset") == 0) {'''
new = '''  } else if (strcmp(method_name, "PlayerSetAspectRatio") == 0) {
    auto arguments = fl_method_call_get_args(method_call);
    int32_t player_id =
        fl_value_get_int(fl_value_lookup_string(arguments, "playerId"));
    auto aspect_v = fl_value_lookup_string(arguments, "aspect");
    std::string aspect;
    if (aspect_v != nullptr && fl_value_get_type(aspect_v) == FL_VALUE_TYPE_STRING) {
      aspect = fl_value_get_string(aspect_v);
    }
    auto player = g_players->Get(player_id);
    if (player != nullptr) {
      player->SetAspectRatio(aspect);
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else if (strcmp(method_name, "PlayerSetScale") == 0) {
    auto arguments = fl_method_call_get_args(method_call);
    int32_t player_id =
        fl_value_get_int(fl_value_lookup_string(arguments, "playerId"));
    double scale = 0.0;
    auto scale_v = fl_value_lookup_string(arguments, "scale");
    if (scale_v != nullptr && fl_value_get_type(scale_v) == FL_VALUE_TYPE_FLOAT) {
      scale = fl_value_get_float(scale_v);
    } else if (scale_v != nullptr && fl_value_get_type(scale_v) == FL_VALUE_TYPE_INT) {
      scale = static_cast<double>(fl_value_get_int(scale_v));
    }
    auto player = g_players->Get(player_id);
    if (player != nullptr) {
      player->SetScale(static_cast<float>(scale));
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else if (strcmp(method_name, "PlayersReset") == 0) {'''
# Also accept the bare "} else {" form from a fresh crop patch.
old_else = old.replace(
    '  } else if (strcmp(method_name, "PlayersReset") == 0) {',
    '  } else {',
)
new_else = new.replace(
    '  } else if (strcmp(method_name, "PlayersReset") == 0) {',
    '  } else {',
)
if old in text:
    path.write_text(text.replace(old, new, 1))
elif old_else in text:
    path.write_text(text.replace(old_else, new_else, 1))
else:
    print(f"warning: dart_vlc PlayerSetScale not patched ({path})", file=sys.stderr)
    sys.exit(1)
print(f"patched dart_vlc PlayerSetScale in {path}", file=sys.stderr)
PY
}

_patch_dart_vlc_plugin_crop_methods() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  if grep -q 'PlayerGetVideoSize' "$file"; then
    return 0
  fi
  python3 - "$file" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = '''  } else if (strcmp(method_name, "PlayerUnregisterTexture") == 0) {
    auto arguments = fl_method_call_get_args(method_call);
    int32_t player_id =
        fl_value_get_int(fl_value_lookup_string(arguments, "playerId"));
    if (g_video_outlets.find(player_id) == g_video_outlets.end()) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "-2", "Texture was not found.", fl_value_new_null()));
    } else {
      g_video_outlets.erase(player_id);
      auto player = g_players->Get(player_id);
      player->SetVideoFrameCallback(nullptr);
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    }
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }'''
new = '''  } else if (strcmp(method_name, "PlayerUnregisterTexture") == 0) {
    auto arguments = fl_method_call_get_args(method_call);
    int32_t player_id =
        fl_value_get_int(fl_value_lookup_string(arguments, "playerId"));
    if (g_video_outlets.find(player_id) == g_video_outlets.end()) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "-2", "Texture was not found.", fl_value_new_null()));
    } else {
      g_video_outlets.erase(player_id);
      auto player = g_players->Get(player_id);
      player->SetVideoFrameCallback(nullptr);
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    }
  } else if (strcmp(method_name, "PlayerGetVideoSize") == 0) {
    auto arguments = fl_method_call_get_args(method_call);
    int32_t player_id =
        fl_value_get_int(fl_value_lookup_string(arguments, "playerId"));
    auto player = g_players->Get(player_id);
    uint32_t w = 0, h = 0;
    if (player != nullptr) {
      player->GetVideoSize(&w, &h);
    }
    g_autoptr(FlValue) map = fl_value_new_map();
    fl_value_set_string_take(map, "width", fl_value_new_int(w));
    fl_value_set_string_take(map, "height", fl_value_new_int(h));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(map));
  } else if (strcmp(method_name, "PlayerSetCropBorder") == 0) {
    auto arguments = fl_method_call_get_args(method_call);
    int32_t player_id =
        fl_value_get_int(fl_value_lookup_string(arguments, "playerId"));
    uint32_t left = static_cast<uint32_t>(
        fl_value_get_int(fl_value_lookup_string(arguments, "left")));
    uint32_t right = static_cast<uint32_t>(
        fl_value_get_int(fl_value_lookup_string(arguments, "right")));
    uint32_t top = static_cast<uint32_t>(
        fl_value_get_int(fl_value_lookup_string(arguments, "top")));
    uint32_t bottom = static_cast<uint32_t>(
        fl_value_get_int(fl_value_lookup_string(arguments, "bottom")));
    uint32_t coded_w = 0, coded_h = 0;
    auto cw_v = fl_value_lookup_string(arguments, "codedWidth");
    auto ch_v = fl_value_lookup_string(arguments, "codedHeight");
    if (cw_v != nullptr) {
      coded_w = static_cast<uint32_t>(fl_value_get_int(cw_v));
    }
    if (ch_v != nullptr) {
      coded_h = static_cast<uint32_t>(fl_value_get_int(ch_v));
    }
    auto player = g_players->Get(player_id);
    if (player != nullptr) {
      player->SetCropBorder(left, right, top, bottom, coded_w, coded_h);
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else if (strcmp(method_name, "PlayerSetAspectRatio") == 0) {
    auto arguments = fl_method_call_get_args(method_call);
    int32_t player_id =
        fl_value_get_int(fl_value_lookup_string(arguments, "playerId"));
    auto aspect_v = fl_value_lookup_string(arguments, "aspect");
    std::string aspect;
    if (aspect_v != nullptr && fl_value_get_type(aspect_v) == FL_VALUE_TYPE_STRING) {
      aspect = fl_value_get_string(aspect_v);
    }
    auto player = g_players->Get(player_id);
    if (player != nullptr) {
      player->SetAspectRatio(aspect);
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else if (strcmp(method_name, "PlayerSetScale") == 0) {
    auto arguments = fl_method_call_get_args(method_call);
    int32_t player_id =
        fl_value_get_int(fl_value_lookup_string(arguments, "playerId"));
    double scale = 0.0;
    auto scale_v = fl_value_lookup_string(arguments, "scale");
    if (scale_v != nullptr && fl_value_get_type(scale_v) == FL_VALUE_TYPE_FLOAT) {
      scale = fl_value_get_float(scale_v);
    } else if (scale_v != nullptr && fl_value_get_type(scale_v) == FL_VALUE_TYPE_INT) {
      scale = static_cast<double>(fl_value_get_int(scale_v));
    }
    auto player = g_players->Get(player_id);
    if (player != nullptr) {
      player->SetScale(static_cast<float>(scale));
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }'''
if old not in text:
    print(f"warning: dart_vlc plugin crop methods not patched ({path})", file=sys.stderr)
    sys.exit(1)
path.write_text(text.replace(old, new, 1))
print(f"patched dart_vlc plugin crop methods in {path}", file=sys.stderr)
PY
}

while IFS= read -r -d '' player_cc; do
  header="${player_cc%.cc}.h"
  # player.h lives next to player.cc
  header="$(dirname "$player_cc")/player.h"
  _patch_dart_vlc_player_crop_api "$header" "$player_cc"
done < <(find "$_pub_cache/hosted/pub.dev" -path '*/dart_vlc-*/core/player/player.cc' -print0 2>/dev/null)

while IFS= read -r -d '' player_cc; do
  header="$(dirname "$player_cc")/player.h"
  _patch_dart_vlc_player_crop_api "$header" "$player_cc"
done < <(find "$ROOT/desktop-flutter" -path '*/.plugin_symlinks/dart_vlc/core/player/player.cc' -print0 2>/dev/null)

while IFS= read -r -d '' plugin_cc; do
  _patch_dart_vlc_plugin_crop_methods "$plugin_cc"
  _patch_dart_vlc_plugin_set_scale_method "$plugin_cc"
done < <(find "$_pub_cache/hosted/pub.dev" -path '*/dart_vlc-*/linux/dart_vlc_plugin.cc' -print0 2>/dev/null)

while IFS= read -r -d '' plugin_cc; do
  _patch_dart_vlc_plugin_crop_methods "$plugin_cc"
  _patch_dart_vlc_plugin_set_scale_method "$plugin_cc"
done < <(find "$ROOT/desktop-flutter" -path '*/.plugin_symlinks/dart_vlc/linux/dart_vlc_plugin.cc' -print0 2>/dev/null)

# dart_vlc: PlayerRegisterTexture leaves response=nullptr when playerId already
# exists (Flutter hot restart). That trips FL_IS_METHOD_RESPONSE and kills the
# embedder ("Lost connection to device").
_patch_dart_vlc_hot_restart_texture() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  if grep -q 'HOMECINEMA: hot-restart texture' "$file"; then
    return 0
  fi
  python3 - "$file" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = '''  if (strcmp(method_name, "PlayerRegisterTexture") == 0) {
    auto arguments = fl_method_call_get_args(method_call);
    int32_t player_id =
        fl_value_get_int(fl_value_lookup_string(arguments, "playerId"));
    auto [it, added] = g_video_outlets.try_emplace(player_id, nullptr);
    if (added) {
      it->second = video_outlet_new();
      FL_PIXEL_BUFFER_TEXTURE_GET_CLASS(it->second)->copy_pixels =
          video_outlet_copy_pixels;
      fl_texture_registrar_register_texture(self->texture_registrar,
                                            FL_TEXTURE(it->second));
      auto video_outlet_private =
          (VideoOutletPrivate*)video_outlet_get_instance_private(it->second);
      video_outlet_private->texture_id =
          reinterpret_cast<int64_t>(FL_TEXTURE(it->second));
      auto player = g_players->Get(player_id);
      player->SetVideoFrameCallback(
          [texture_registrar = self->texture_registrar,
           video_outlet_ptr = it->second,
           video_outlet_private = video_outlet_private](
              uint8_t* frame, int32_t width, int32_t height) -> void {
            video_outlet_private->buffer = frame;
            video_outlet_private->video_width = width;
            video_outlet_private->video_height = height;
            fl_texture_registrar_mark_texture_frame_available(
                texture_registrar, FL_TEXTURE(video_outlet_ptr));
          });

      response = FL_METHOD_RESPONSE(fl_method_success_response_new(
          fl_value_new_int(video_outlet_private->texture_id)));
    }

  } else if (strcmp(method_name, "PlayerUnregisterTexture") == 0) {
    auto arguments = fl_method_call_get_args(method_call);
    int32_t player_id =
        fl_value_get_int(fl_value_lookup_string(arguments, "playerId"));
    if (g_video_outlets.find(player_id) == g_video_outlets.end()) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "-2", "Texture was not found.", fl_value_new_null()));
    } else {
      g_video_outlets.erase(player_id);
      auto player = g_players->Get(player_id);
      player->SetVideoFrameCallback(nullptr);
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    }'''
new = '''  if (strcmp(method_name, "PlayerRegisterTexture") == 0) {
    // HOMECINEMA: hot-restart texture — never leave response null when the
    // playerId already has an outlet from a previous Dart isolate.
    auto arguments = fl_method_call_get_args(method_call);
    int32_t player_id =
        fl_value_get_int(fl_value_lookup_string(arguments, "playerId"));
    auto existing = g_video_outlets.find(player_id);
    if (existing != g_video_outlets.end()) {
      auto stale_player = g_players->Get(player_id);
      if (stale_player != nullptr) {
        stale_player->SetVideoFrameCallback(nullptr);
      }
      // HOMECINEMA: abandon stale Soft Texture — never unregister across a
      // hot-restart registrar boundary (see PlayersReset).
      g_video_outlets.erase(existing);
    }
    auto [it, added] = g_video_outlets.try_emplace(player_id, nullptr);
    (void)added;
    it->second = video_outlet_new();
    FL_PIXEL_BUFFER_TEXTURE_GET_CLASS(it->second)->copy_pixels =
        video_outlet_copy_pixels;
    fl_texture_registrar_register_texture(self->texture_registrar,
                                          FL_TEXTURE(it->second));
    auto video_outlet_private =
        (VideoOutletPrivate*)video_outlet_get_instance_private(it->second);
    video_outlet_private->texture_id =
        reinterpret_cast<int64_t>(FL_TEXTURE(it->second));
    auto player = g_players->Get(player_id);
    if (player != nullptr) {
      player->SetVideoFrameCallback(
          [texture_registrar = self->texture_registrar,
           video_outlet_ptr = it->second,
           video_outlet_private = video_outlet_private](
              uint8_t* frame, int32_t width, int32_t height) -> void {
            video_outlet_private->buffer = frame;
            video_outlet_private->video_width = width;
            video_outlet_private->video_height = height;
            fl_texture_registrar_mark_texture_frame_available(
                texture_registrar, FL_TEXTURE(video_outlet_ptr));
          });
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(
        fl_value_new_int(video_outlet_private->texture_id)));

  } else if (strcmp(method_name, "PlayerUnregisterTexture") == 0) {
    auto arguments = fl_method_call_get_args(method_call);
    int32_t player_id =
        fl_value_get_int(fl_value_lookup_string(arguments, "playerId"));
    auto it = g_video_outlets.find(player_id);
    if (it == g_video_outlets.end()) {
      // HOMECINEMA: idempotent after PlayersReset / double-dispose.
      auto player = g_players->Get(player_id);
      if (player != nullptr) {
        player->SetVideoFrameCallback(nullptr);
      }
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    } else {
      auto player = g_players->Get(player_id);
      if (player != nullptr) {
        player->SetVideoFrameCallback(nullptr);
      }
      if (it->second != nullptr) {
        fl_texture_registrar_unregister_texture(self->texture_registrar,
                                                FL_TEXTURE(it->second));
      }
      g_video_outlets.erase(it);
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    }'''
if old not in text:
    print(f"warning: dart_vlc hot-restart texture not patched ({path})", file=sys.stderr)
    sys.exit(0)
path.write_text(text.replace(old, new, 1))
print(f"patched dart_vlc hot-restart texture in {path}", file=sys.stderr)
PY
}

# Upgrade already-patched hot-restart texture: abandon Soft Texture + idempotent
# unregister (older patch unregistered across a possibly-dead registrar).
_patch_dart_vlc_hot_restart_texture_abandon() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  if grep -q 'abandon stale Soft Texture' "$file"; then
    return 0
  fi
  if ! grep -q 'HOMECINEMA: hot-restart texture' "$file"; then
    return 0
  fi
  python3 - "$file" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = '''      if (existing->second != nullptr) {
        fl_texture_registrar_unregister_texture(
            self->texture_registrar, FL_TEXTURE(existing->second));
      }
      g_video_outlets.erase(existing);'''
new = '''      // HOMECINEMA: abandon stale Soft Texture — never unregister across a
      // hot-restart registrar boundary (see PlayersReset).
      g_video_outlets.erase(existing);'''
if old in text:
    text = text.replace(old, new, 1)
old2 = '''    if (it == g_video_outlets.end()) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "-2", "Texture was not found.", fl_value_new_null()));
    } else {
      if (it->second != nullptr) {
        auto* release_priv =
            (VideoOutletPrivate*)video_outlet_get_instance_private(it->second);
        video_outlet_release_frames(release_priv);
        fl_texture_registrar_unregister_texture(self->texture_registrar,
                                                FL_TEXTURE(it->second));
      }
      g_video_outlets.erase(it);
      auto player = g_players->Get(player_id);
      if (player != nullptr) {
        player->SetVideoFrameCallback(nullptr);
      }
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    }'''
new2 = '''    if (it == g_video_outlets.end()) {
      // HOMECINEMA: idempotent after PlayersReset / double-dispose — do not
      // throw PlatformException into Dart (ZONE noise / isolate instability).
      auto player = g_players->Get(player_id);
      if (player != nullptr) {
        player->SetVideoFrameCallback(nullptr);
      }
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    } else {
      auto player = g_players->Get(player_id);
      if (player != nullptr) {
        player->SetVideoFrameCallback(nullptr);
      }
      if (it->second != nullptr) {
        auto* release_priv =
            (VideoOutletPrivate*)video_outlet_get_instance_private(it->second);
        video_outlet_release_frames(release_priv);
        fl_texture_registrar_unregister_texture(self->texture_registrar,
                                                FL_TEXTURE(it->second));
      }
      g_video_outlets.erase(it);
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    }'''
if old2 in text:
    text = text.replace(old2, new2, 1)
else:
    old2b = '''    if (it == g_video_outlets.end()) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "-2", "Texture was not found.", fl_value_new_null()));
    } else {
      if (it->second != nullptr) {
        fl_texture_registrar_unregister_texture(self->texture_registrar,
                                                FL_TEXTURE(it->second));
      }
      g_video_outlets.erase(it);
      auto player = g_players->Get(player_id);
      if (player != nullptr) {
        player->SetVideoFrameCallback(nullptr);
      }
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    }'''
    new2b = '''    if (it == g_video_outlets.end()) {
      // HOMECINEMA: idempotent after PlayersReset / double-dispose — do not
      // throw PlatformException into Dart (ZONE noise / isolate instability).
      auto player = g_players->Get(player_id);
      if (player != nullptr) {
        player->SetVideoFrameCallback(nullptr);
      }
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    } else {
      auto player = g_players->Get(player_id);
      if (player != nullptr) {
        player->SetVideoFrameCallback(nullptr);
      }
      if (it->second != nullptr) {
        fl_texture_registrar_unregister_texture(self->texture_registrar,
                                                FL_TEXTURE(it->second));
      }
      g_video_outlets.erase(it);
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    }'''
    if old2b in text:
        text = text.replace(old2b, new2b, 1)
path.write_text(text)
print(f"upgraded dart_vlc hot-restart Soft Texture abandon in {path}", file=sys.stderr)
PY
}

while IFS= read -r -d '' plugin_cc; do
  _patch_dart_vlc_hot_restart_texture "$plugin_cc"
  _patch_dart_vlc_hot_restart_texture_abandon "$plugin_cc"
done < <(find "$_pub_cache/hosted/pub.dev" -path '*/dart_vlc-*/linux/dart_vlc_plugin.cc' -print0 2>/dev/null)

while IFS= read -r -d '' plugin_cc; do
  _patch_dart_vlc_hot_restart_texture "$plugin_cc"
  _patch_dart_vlc_hot_restart_texture_abandon "$plugin_cc"
done < <(find "$ROOT/desktop-flutter" -path '*/.plugin_symlinks/dart_vlc/linux/dart_vlc_plugin.cc' -print0 2>/dev/null)

# PlayerCreate reuses a stale native Player on hot restart (same id, no Dispose).
_patch_dart_vlc_hot_restart_player_create() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  if grep -q 'HOMECINEMA: hot-restart PlayerCreate' "$file"; then
    return 0
  fi
  python3 - "$file" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = '''  auto player = g_players->Get(id);
  if (!player) {
    // HOMECINEMA: pass commandlineArguments into libvlc_new
    // argv[0] must be a program name. Do not force --codec=avcodec — that
    // collapses video FPS (software H.264). Music opts in from Dart.
    if (args.empty() || args.front().rfind("--", 0) == 0) {
      args.insert(args.begin(), "homecinema");
    }
    g_players->Create(
        id, std::move(std::make_unique<Player>(args)));
    player = g_players->Get(id);
  }'''
new = '''  auto player = g_players->Get(id);
  // HOMECINEMA: hot-restart PlayerCreate — Dart can reuse ids without Dispose.
  if (player) {
    g_players->Dispose(id);
    player = nullptr;
  }
  if (!player) {
    // HOMECINEMA: pass commandlineArguments into libvlc_new
    // argv[0] must be a program name. Do not force --codec=avcodec — that
    // collapses video FPS (software H.264). Music opts in from Dart.
    if (args.empty() || args.front().rfind("--", 0) == 0) {
      args.insert(args.begin(), "homecinema");
    }
    g_players->Create(
        id, std::move(std::make_unique<Player>(args)));
    player = g_players->Get(id);
  }'''
if old not in text:
    print(f"warning: dart_vlc hot-restart PlayerCreate not patched ({path})", file=sys.stderr)
    sys.exit(0)
path.write_text(text.replace(old, new, 1))
print(f"patched dart_vlc hot-restart PlayerCreate in {path}", file=sys.stderr)
PY
}

while IFS= read -r -d '' api_cc; do
  _patch_dart_vlc_hot_restart_player_create "$api_cc"
done < <(find "$_pub_cache/hosted/pub.dev" -path '*/dart_vlc-*/core/api/api.cc' -print0 2>/dev/null)

while IFS= read -r -d '' api_cc; do
  _patch_dart_vlc_hot_restart_player_create "$api_cc"
done < <(find "$ROOT/desktop-flutter" -path '*/.plugin_symlinks/dart_vlc/core/api/api.cc' -print0 2>/dev/null)

# InstanceHandler::DisposeAll — required so hot restart can free music players
# that never registered a Flutter texture.
_patch_dart_vlc_instance_handler_dispose_all() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  if grep -q 'HOMECINEMA: DisposeAll' "$file"; then
    return 0
  fi
  python3 - "$file" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = '''  void Dispose(int32_t id);

 private:
  std::mutex mutex_;
  std::unordered_map<int32_t, std::unique_ptr<type>> instances;
};'''
new = '''  void Dispose(int32_t id);

  // HOMECINEMA: DisposeAll — drop every native instance (Flutter hot restart).
  void DisposeAll();

 private:
  std::mutex mutex_;
  std::unordered_map<int32_t, std::unique_ptr<type>> instances;
};'''
if old not in text:
    print(f"warning: dart_vlc InstanceHandler DisposeAll decl not patched ({path})", file=sys.stderr)
    sys.exit(0)
text = text.replace(old, new, 1)
old_impl = '''template <typename type>
void InstanceHandler<type>::Dispose(int32_t id) {
  std::lock_guard<std::mutex> lock(mutex_);
  instances.erase(id);
}

#endif'''
new_impl = '''template <typename type>
void InstanceHandler<type>::Dispose(int32_t id) {
  std::lock_guard<std::mutex> lock(mutex_);
  instances.erase(id);
}

template <typename type>
void InstanceHandler<type>::DisposeAll() {
  // HOMECINEMA: DisposeAll
  std::lock_guard<std::mutex> lock(mutex_);
  instances.clear();
}

#endif'''
if old_impl not in text:
    print(f"warning: dart_vlc InstanceHandler DisposeAll impl not patched ({path})", file=sys.stderr)
    sys.exit(0)
path.write_text(text.replace(old_impl, new_impl, 1))
print(f"patched dart_vlc InstanceHandler DisposeAll in {path}", file=sys.stderr)
PY
}

while IFS= read -r -d '' hdr; do
  _patch_dart_vlc_instance_handler_dispose_all "$hdr"
done < <(find "$_pub_cache/hosted/pub.dev" -path '*/dart_vlc-*/core/utils/instance_handler.h' -print0 2>/dev/null)

while IFS= read -r -d '' hdr; do
  _patch_dart_vlc_instance_handler_dispose_all "$hdr"
done < <(find "$ROOT/desktop-flutter" -path '*/.plugin_symlinks/dart_vlc/core/utils/instance_handler.h' -print0 2>/dev/null)

# PlayersReset method channel — tear down ALL native players at Dart isolate
# start (hot restart). Stale Soft Texture callbacks into a dead Flutter texture
# registrar kill the embedder; orphan audio is the symptom. Never unregister
# Soft Texture outlets here — the registrar may already be gone after restart.
_patch_dart_vlc_players_reset() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  # Upgrade older PlayersReset that still unregistered Soft Texture outlets.
  if grep -q 'HOMECINEMA: PlayersReset' "$file"; then
    if grep -q 'do NOT unregister FlPixelBuffer outlets' "$file"; then
      return 0
    fi
    python3 - "$file" <<'PY'
import pathlib, sys, re
path = pathlib.Path(sys.argv[1])
text = path.read_text()
pat = re.compile(
    r'  \} else if \(strcmp\(method_name, "PlayersReset"\) == 0\) \{.*?'
    r'    g_players->DisposeAll\(\);\n'
    r'    response = FL_METHOD_RESPONSE\(\n'
    r'        fl_method_success_response_new\(fl_value_new_null\(\)\)\);\n'
    r'  \} else \{',
    re.S,
)
new = '''  } else if (strcmp(method_name, "PlayersReset") == 0) {
    // HOMECINEMA: PlayersReset — stop every native Player left behind by a
    // previous Dart isolate (Flutter hot restart / quit).
    // Soft Texture: do NOT unregister FlPixelBuffer outlets here. After a
    // hot restart the engine's texture registrar may already be gone while
    // g_video_outlets still holds pointers — unregister SEGV's the embedder
    // ("Lost connection to device"). Abandon outlets; RegisterTexture will
    // replace by player id without touching the stale registrar entries.
    for (auto& entry : g_video_outlets) {
      auto player = g_players->Get(entry.first);
      if (player != nullptr) {
        player->SetVideoFrameCallback(nullptr);
        player->SetHWND(0);
        player->Stop();
      }
    }
    g_video_outlets.clear();
    g_players->DisposeAll();
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else {'''
m = pat.search(text)
if not m:
    print(f"warning: dart_vlc PlayersReset upgrade skipped ({path})", file=sys.stderr)
    sys.exit(0)
path.write_text(text[:m.start()] + new + text[m.end():])
print(f"upgraded dart_vlc PlayersReset (abandon Soft Texture) in {path}", file=sys.stderr)
PY
    return 0
  fi
  python3 - "$file" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = '''  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}'''
new = '''  } else if (strcmp(method_name, "PlayersReset") == 0) {
    // HOMECINEMA: PlayersReset — stop every native Player left behind by a
    // previous Dart isolate (Flutter hot restart / quit).
    // Soft Texture: do NOT unregister FlPixelBuffer outlets here. After a
    // hot restart the engine's texture registrar may already be gone while
    // g_video_outlets still holds pointers — unregister SEGV's the embedder
    // ("Lost connection to device"). Abandon outlets; RegisterTexture will
    // replace by player id without touching the stale registrar entries.
    for (auto& entry : g_video_outlets) {
      auto player = g_players->Get(entry.first);
      if (player != nullptr) {
        player->SetVideoFrameCallback(nullptr);
        player->SetHWND(0);
        player->Stop();
      }
    }
    g_video_outlets.clear();
    g_players->DisposeAll();
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  if (response == nullptr) {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}'''
if old not in text:
    print(f"warning: dart_vlc PlayersReset not patched ({path})", file=sys.stderr)
    sys.exit(0)
path.write_text(text.replace(old, new, 1))
print(f"patched dart_vlc PlayersReset in {path}", file=sys.stderr)
PY
}

while IFS= read -r -d '' plugin_cc; do
  _patch_dart_vlc_players_reset "$plugin_cc"
done < <(find "$_pub_cache/hosted/pub.dev" -path '*/dart_vlc-*/linux/dart_vlc_plugin.cc' -print0 2>/dev/null)

while IFS= read -r -d '' plugin_cc; do
  _patch_dart_vlc_players_reset "$plugin_cc"
done < <(find "$ROOT/desktop-flutter" -path '*/.plugin_symlinks/dart_vlc/linux/dart_vlc_plugin.cc' -print0 2>/dev/null)

# Soft Texture Wayland: expose PlayerSetPreferredVideoSize so Dart can shrink
# libVLC RGBA output to the painted pane (cuts CPU→GPU upload bandwidth).
_patch_dart_vlc_preferred_video_size() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  if grep -q 'PlayerSetPreferredVideoSize' "$file"; then
    return 0
  fi
  python3 - "$file" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
needle = '  } else if (strcmp(method_name, "PlayerSetScale") == 0) {'
if needle not in text:
    # Fall back: insert before PlayersReset / not-implemented tail after Unregister.
    alt = '  } else if (strcmp(method_name, "PlayersReset") == 0) {'
    if alt not in text:
        print(f"warning: dart_vlc PlayerSetPreferredVideoSize not patched ({path})", file=sys.stderr)
        sys.exit(0)
    insert_at = text.find(alt)
else:
    # Insert AFTER the whole PlayerSetScale block — find the next "} else if" / "} else {"
    start = text.find(needle)
    # Find end of PlayerSetScale handler: response = ... null())); then closing brace before next else
    rest = text[start:]
    marker = 'fl_value_new_null()));\n  } else'
    idx = rest.find(marker)
    if idx < 0:
        print(f"warning: dart_vlc PlayerSetPreferredVideoSize anchor missing ({path})", file=sys.stderr)
        sys.exit(0)
    insert_at = start + idx + len('fl_value_new_null()));\n')

block = '''  } else if (strcmp(method_name, "PlayerSetPreferredVideoSize") == 0) {
    // HOMECINEMA: Soft Texture — shrink RGBA vout toward display size.
    auto arguments = fl_method_call_get_args(method_call);
    int32_t player_id =
        fl_value_get_int(fl_value_lookup_string(arguments, "playerId"));
    int32_t width =
        fl_value_get_int(fl_value_lookup_string(arguments, "width"));
    int32_t height =
        fl_value_get_int(fl_value_lookup_string(arguments, "height"));
    auto player = g_players->Get(player_id);
    if (player != nullptr && width > 0 && height > 0) {
      player->SetVideoWidth(width);
      player->SetVideoHeight(height);
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
'''
# When inserting after SetScale's closing, block already starts with "} else if"
# so we replace the following "} else" with block + "} else" — simpler: splice before "} else"
# at insert_at which currently points at "  } else"
text = text[:insert_at] + block + text[insert_at:]
path.write_text(text)
print(f"patched dart_vlc PlayerSetPreferredVideoSize in {path}", file=sys.stderr)
PY
}

while IFS= read -r -d '' plugin_cc; do
  _patch_dart_vlc_preferred_video_size "$plugin_cc"
done < <(find "$_pub_cache/hosted/pub.dev" -path '*/dart_vlc-*/linux/dart_vlc_plugin.cc' -print0 2>/dev/null)

while IFS= read -r -d '' plugin_cc; do
  _patch_dart_vlc_preferred_video_size "$plugin_cc"
done < <(find "$ROOT/desktop-flutter" -path '*/.plugin_symlinks/dart_vlc/linux/dart_vlc_plugin.cc' -print0 2>/dev/null)

# Soft Texture Wayland: FlPixelBufferTexture + owned double-buffer present.
# Never point Flutter at libVLC's live RGBA buffer (tear). Never reintroduce
# unlocked FlTextureGL upload (also tore). Soft Stack chrome/SRT stay over Texture.
_patch_dart_vlc_video_outlet_gl() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  if grep -q 'HOMECINEMA: Soft Texture double-buffer' "$file"; then
    return 0
  fi
  cat > "$file" <<'EOF'
// This file is a part of dart_vlc (https://github.com/alexmercerind/dart_vlc)
//
// Copyright (C) 2021-2022 Hitesh Kumar Saini <saini123hitesh@gmail.com>
//
// HOMECINEMA: Soft Texture double-buffer — owned RGBA fronts for FlPixelBuffer.
// libVLC frame callbacks memcpy into the non-returned buffer, then publish.
// Flutter's copy_pixels returns the last published buffer and must remain valid
// until the next copy_pixels (never overwrite last_returned). Soft Stack
// chrome/SRT stay over Texture; display-sized preferred RGBA cuts upload BW.
// Do not reintroduce unlocked FlTextureGL upload (raced libVLC and tore frames).

#ifndef VIDEO_OUTLET_H_
#define VIDEO_OUTLET_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <cstdint>
#include <cstdlib>
#include <cstring>

#include "dart_vlc_plugin.h"

struct _VideoOutletClass {
  FlPixelBufferTextureClass parent_class;
};

struct VideoOutletPrivate {
  int64_t texture_id = 0;
  GMutex lock;
  bool lock_ready = false;
  uint8_t* slots[2] = {nullptr, nullptr};
  size_t caps[2] = {0, 0};
  int display = 0;
  int last_returned = -1;
  // Legacy alias: points at slots[display] after present.
  uint8_t* buffer = nullptr;
  int32_t video_width = 0;
  int32_t video_height = 0;
};

G_DECLARE_DERIVABLE_TYPE(VideoOutlet, video_outlet, DART_VLC, VIDEO_OUTLET,
                         FlPixelBufferTexture)

G_DEFINE_TYPE_WITH_CODE(VideoOutlet, video_outlet,
                        fl_pixel_buffer_texture_get_type(),
                        G_ADD_PRIVATE(VideoOutlet))

static void video_outlet_ensure_lock(VideoOutletPrivate* p) {
  if (p == nullptr || p->lock_ready) {
    return;
  }
  g_mutex_init(&p->lock);
  p->lock_ready = true;
}

static void video_outlet_release_frames(VideoOutletPrivate* p) {
  if (p == nullptr) {
    return;
  }
  video_outlet_ensure_lock(p);
  g_mutex_lock(&p->lock);
  free(p->slots[0]);
  free(p->slots[1]);
  p->slots[0] = nullptr;
  p->slots[1] = nullptr;
  p->caps[0] = 0;
  p->caps[1] = 0;
  p->display = 0;
  p->last_returned = -1;
  p->buffer = nullptr;
  p->video_width = 0;
  p->video_height = 0;
  g_mutex_unlock(&p->lock);
}

// Copy libVLC RGBA into the slot Flutter is not currently reading, then publish.
static void video_outlet_present_frame(VideoOutletPrivate* p,
                                       uint8_t* frame,
                                       int32_t width,
                                       int32_t height) {
  if (p == nullptr || frame == nullptr || width <= 0 || height <= 0) {
    return;
  }
  const size_t nbytes =
      static_cast<size_t>(width) * static_cast<size_t>(height) * 4u;
  // Sanity: Soft Texture preferred size is capped; reject absurd frames.
  if (nbytes == 0 || nbytes > (64u * 1024u * 1024u)) {
    return;
  }
  video_outlet_ensure_lock(p);
  g_mutex_lock(&p->lock);
  int target = 0;
  if (p->last_returned == 0) {
    target = 1;
  } else if (p->last_returned == 1) {
    target = 0;
  } else {
    target = 1 - p->display;
  }
  if (p->caps[target] < nbytes) {
    free(p->slots[target]);
    p->slots[target] = static_cast<uint8_t*>(malloc(nbytes));
    p->caps[target] = p->slots[target] != nullptr ? nbytes : 0;
  }
  if (p->slots[target] == nullptr) {
    g_mutex_unlock(&p->lock);
    return;
  }
  memcpy(p->slots[target], frame, nbytes);
  p->display = target;
  p->buffer = p->slots[target];
  p->video_width = width;
  p->video_height = height;
  g_mutex_unlock(&p->lock);
}

static gboolean video_outlet_copy_pixels(FlPixelBufferTexture* texture,
                                         const uint8_t** out_buffer,
                                         uint32_t* width, uint32_t* height,
                                         GError** error) {
  // Never hand Flutter a null buffer — embedder SEGV on Soft Texture teardown
  // / pre-first-frame / hot-restart races.
  static const uint8_t kEmptyPixel[4] = {0, 0, 0, 255};
  auto video_outlet_private =
      (VideoOutletPrivate*)video_outlet_get_instance_private(
          DART_VLC_VIDEO_OUTLET(texture));
  if (video_outlet_private == nullptr) {
    *out_buffer = kEmptyPixel;
    *width = 1;
    *height = 1;
    return TRUE;
  }
  video_outlet_ensure_lock(video_outlet_private);
  g_mutex_lock(&video_outlet_private->lock);
  uint8_t* slot = video_outlet_private->slots[video_outlet_private->display];
  if (slot == nullptr || video_outlet_private->video_width <= 0 ||
      video_outlet_private->video_height <= 0) {
    g_mutex_unlock(&video_outlet_private->lock);
    *out_buffer = kEmptyPixel;
    *width = 1;
    *height = 1;
    return TRUE;
  }
  video_outlet_private->last_returned = video_outlet_private->display;
  *out_buffer = slot;
  *width = static_cast<uint32_t>(video_outlet_private->video_width);
  *height = static_cast<uint32_t>(video_outlet_private->video_height);
  g_mutex_unlock(&video_outlet_private->lock);
  return TRUE;
}

static VideoOutlet* video_outlet_new() {
  return DART_VLC_VIDEO_OUTLET(g_object_new(video_outlet_get_type(), nullptr));
}

static void video_outlet_class_init(VideoOutletClass* klass) {
  FL_PIXEL_BUFFER_TEXTURE_CLASS(klass)->copy_pixels = video_outlet_copy_pixels;
}

static void video_outlet_init(VideoOutlet* self) {
  auto* p = (VideoOutletPrivate*)video_outlet_get_instance_private(self);
  video_outlet_ensure_lock(p);
}

#endif
EOF
  echo "patched dart_vlc Soft Texture double-buffer outlet in $file" >&2
}

# Soft Texture: frame callback must present via owned double-buffer (not raw ptr).
_patch_dart_vlc_soft_texture_present_callback() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  if grep -q 'Skip mark when present no-ops' "$file"; then
    return 0
  fi
  if grep -q 'video_outlet_present_frame(' "$file"; then
    # Upgrade: skip mark_texture_frame_available when present no-ops.
    python3 - "$file" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = '''            // HOMECINEMA: Soft Texture double-buffer present (owned RGBA).
            video_outlet_present_frame(video_outlet_private, frame, width,
                                       height);
            fl_texture_registrar_mark_texture_frame_available(
                texture_registrar, FL_TEXTURE(video_outlet_ptr));'''
new = '''            // HOMECINEMA: Soft Texture double-buffer present (owned RGBA).
            // Skip mark when present no-ops so we never wake the rasterizer on
            // a released / empty Soft Texture during hot restart teardown.
            video_outlet_present_frame(video_outlet_private, frame, width,
                                       height);
            if (video_outlet_private == nullptr ||
                video_outlet_private->video_width <= 0 ||
                video_outlet_private->video_height <= 0) {
              return;
            }
            fl_texture_registrar_mark_texture_frame_available(
                texture_registrar, FL_TEXTURE(video_outlet_ptr));'''
if old not in text:
    sys.exit(0)
path.write_text(text.replace(old, new))
print(f"upgraded dart_vlc Soft Texture present skip-mark in {path}", file=sys.stderr)
PY
    return 0
  fi
  python3 - "$file" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = '''              uint8_t* frame, int32_t width, int32_t height) -> void {
            video_outlet_private->buffer = frame;
            video_outlet_private->video_width = width;
            video_outlet_private->video_height = height;
            fl_texture_registrar_mark_texture_frame_available(
                texture_registrar, FL_TEXTURE(video_outlet_ptr));
          });'''
new = '''              uint8_t* frame, int32_t width, int32_t height) -> void {
            // HOMECINEMA: Soft Texture double-buffer present (owned RGBA).
            // Skip mark when present no-ops so we never wake the rasterizer on
            // a released / empty Soft Texture during hot restart teardown.
            video_outlet_present_frame(video_outlet_private, frame, width,
                                       height);
            if (video_outlet_private == nullptr ||
                video_outlet_private->video_width <= 0 ||
                video_outlet_private->video_height <= 0) {
              return;
            }
            fl_texture_registrar_mark_texture_frame_available(
                texture_registrar, FL_TEXTURE(video_outlet_ptr));
          });'''
if old not in text:
    print(f"warning: dart_vlc Soft Texture present callback not patched ({path})", file=sys.stderr)
    sys.exit(0)
count = text.count(old)
text = text.replace(old, new)
path.write_text(text)
print(f"patched dart_vlc Soft Texture present callback x{count} in {path}", file=sys.stderr)
PY
}

# Soft Texture copy_pixels: never return a null buffer to the embedder.
_patch_dart_vlc_soft_texture_copy_pixels_empty() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  if grep -q 'kEmptyPixel' "$file"; then
    return 0
  fi
  if ! grep -q 'video_outlet_copy_pixels' "$file"; then
    return 0
  fi
  python3 - "$file" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = '''static gboolean video_outlet_copy_pixels(FlPixelBufferTexture* texture,
                                         const uint8_t** out_buffer,
                                         uint32_t* width, uint32_t* height,
                                         GError** error) {
  auto video_outlet_private =
      (VideoOutletPrivate*)video_outlet_get_instance_private(
          DART_VLC_VIDEO_OUTLET(texture));
  video_outlet_ensure_lock(video_outlet_private);
  g_mutex_lock(&video_outlet_private->lock);
  video_outlet_private->last_returned = video_outlet_private->display;
  *out_buffer = video_outlet_private->slots[video_outlet_private->display];
  *width = static_cast<uint32_t>(video_outlet_private->video_width);
  *height = static_cast<uint32_t>(video_outlet_private->video_height);
  g_mutex_unlock(&video_outlet_private->lock);
  return TRUE;
}'''
new = '''static gboolean video_outlet_copy_pixels(FlPixelBufferTexture* texture,
                                         const uint8_t** out_buffer,
                                         uint32_t* width, uint32_t* height,
                                         GError** error) {
  // Never hand Flutter a null buffer — embedder SEGV on Soft Texture teardown
  // / pre-first-frame / hot-restart races.
  static const uint8_t kEmptyPixel[4] = {0, 0, 0, 255};
  auto video_outlet_private =
      (VideoOutletPrivate*)video_outlet_get_instance_private(
          DART_VLC_VIDEO_OUTLET(texture));
  if (video_outlet_private == nullptr) {
    *out_buffer = kEmptyPixel;
    *width = 1;
    *height = 1;
    return TRUE;
  }
  video_outlet_ensure_lock(video_outlet_private);
  g_mutex_lock(&video_outlet_private->lock);
  uint8_t* slot = video_outlet_private->slots[video_outlet_private->display];
  if (slot == nullptr || video_outlet_private->video_width <= 0 ||
      video_outlet_private->video_height <= 0) {
    g_mutex_unlock(&video_outlet_private->lock);
    *out_buffer = kEmptyPixel;
    *width = 1;
    *height = 1;
    return TRUE;
  }
  video_outlet_private->last_returned = video_outlet_private->display;
  *out_buffer = slot;
  *width = static_cast<uint32_t>(video_outlet_private->video_width);
  *height = static_cast<uint32_t>(video_outlet_private->video_height);
  g_mutex_unlock(&video_outlet_private->lock);
  return TRUE;
}'''
if old not in text:
    print(f"warning: dart_vlc Soft Texture copy_pixels empty not patched ({path})", file=sys.stderr)
    sys.exit(0)
path.write_text(text.replace(old, new, 1))
print(f"patched dart_vlc Soft Texture copy_pixels empty in {path}", file=sys.stderr)
PY
}

# Release owned Soft Texture RGBA slots on unregister (avoid leak across leave).
_patch_dart_vlc_soft_texture_release_on_unregister() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  if grep -q 'video_outlet_release_frames(' "$file"; then
    return 0
  fi
  python3 - "$file" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
# Hot-restart unregister path
old = '''      if (it->second != nullptr) {
        fl_texture_registrar_unregister_texture(self->texture_registrar,
                                                FL_TEXTURE(it->second));
      }
      g_video_outlets.erase(it);'''
new = '''      if (it->second != nullptr) {
        auto* release_priv =
            (VideoOutletPrivate*)video_outlet_get_instance_private(it->second);
        video_outlet_release_frames(release_priv);
        fl_texture_registrar_unregister_texture(self->texture_registrar,
                                                FL_TEXTURE(it->second));
      }
      g_video_outlets.erase(it);'''
if old not in text:
    # Stock unregister (pre hot-restart patch)
    old2 = '''      g_video_outlets.erase(player_id);
      auto player = g_players->Get(player_id);
      player->SetVideoFrameCallback(nullptr);'''
    new2 = '''      {
        auto drop = g_video_outlets.find(player_id);
        if (drop != g_video_outlets.end() && drop->second != nullptr) {
          auto* release_priv =
              (VideoOutletPrivate*)video_outlet_get_instance_private(
                  drop->second);
          video_outlet_release_frames(release_priv);
        }
      }
      g_video_outlets.erase(player_id);
      auto player = g_players->Get(player_id);
      player->SetVideoFrameCallback(nullptr);'''
    if old2 not in text:
        print(f"warning: dart_vlc Soft Texture release-on-unregister not patched ({path})", file=sys.stderr)
        sys.exit(0)
    path.write_text(text.replace(old2, new2, 1))
else:
    path.write_text(text.replace(old, new, 1))
print(f"patched dart_vlc Soft Texture release-on-unregister in {path}", file=sys.stderr)
PY
}

_patch_dart_vlc_epoxy_cmake() {
  return 0  # FlPixelBuffer Soft Texture; epoxy unused
  local file="$1"
  [[ -f "$file" ]] || return 0
  if grep -q 'HOMECINEMA_EPOXY' "$file"; then
    return 0
  fi
  python3 - "$file" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
if 'PkgConfig::EPOXY' in text or 'HOMECINEMA_EPOXY' in text:
    sys.exit(0)
old = '''target_link_libraries(${PLUGIN_NAME} PRIVATE
  flutter
  PkgConfig::GTK
  dart_vlc_core
)'''
new = '''# HOMECINEMA_EPOXY: FlTextureGL Soft Texture needs libepoxy.
find_package(PkgConfig REQUIRED)
pkg_check_modules(EPOXY REQUIRED IMPORTED_TARGET epoxy)
target_link_libraries(${PLUGIN_NAME} PRIVATE
  flutter
  PkgConfig::GTK
  PkgConfig::EPOXY
  dart_vlc_core
)'''
if old not in text:
    print(f"warning: dart_vlc epoxy cmake not patched ({path})", file=sys.stderr)
    sys.exit(0)
path.write_text(text.replace(old, new, 1))
print(f"patched dart_vlc epoxy link in {path}", file=sys.stderr)
PY
}

# Do not re-introduce FlTextureGL frame-lock mutex (tore Soft Texture frames).
# Ensure pixel-buffer copy_pixels hook remains for FlPixelBuffer Soft Texture.
_patch_dart_vlc_ensure_pixel_buffer_hook() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  if grep -q 'FL_PIXEL_BUFFER_TEXTURE_GET_CLASS(it->second)->copy_pixels' "$file"; then
    return 0
  fi
  python3 - "$file" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = '    it->second = video_outlet_new();\n    fl_texture_registrar_register_texture'
new = (
    '    it->second = video_outlet_new();\n'
    '    FL_PIXEL_BUFFER_TEXTURE_GET_CLASS(it->second)->copy_pixels =\n'
    '        video_outlet_copy_pixels;\n'
    '    fl_texture_registrar_register_texture'
)
if old not in text:
    sys.exit(0)
path.write_text(text.replace(old, new, 1))
print(f"patched dart_vlc restore pixel-buffer hook in {path}", file=sys.stderr)
PY
}

while IFS= read -r -d '' outlet; do
  _patch_dart_vlc_video_outlet_gl "$outlet"
  _patch_dart_vlc_soft_texture_copy_pixels_empty "$outlet"
done < <(find "$_pub_cache/hosted/pub.dev" -path '*/dart_vlc-*/linux/include/dart_vlc/dart_vlc_video_outlet.h' -print0 2>/dev/null)

while IFS= read -r -d '' outlet; do
  _patch_dart_vlc_video_outlet_gl "$outlet"
  _patch_dart_vlc_soft_texture_copy_pixels_empty "$outlet"
done < <(find "$ROOT/desktop-flutter" -path '*/.plugin_symlinks/dart_vlc/linux/include/dart_vlc/dart_vlc_video_outlet.h' -print0 2>/dev/null)

while IFS= read -r -d '' plugin_cc; do
  _patch_dart_vlc_soft_texture_present_callback "$plugin_cc"
  _patch_dart_vlc_soft_texture_release_on_unregister "$plugin_cc"
  _patch_dart_vlc_ensure_pixel_buffer_hook "$plugin_cc"
done < <(find "$_pub_cache/hosted/pub.dev" -path '*/dart_vlc-*/linux/dart_vlc_plugin.cc' -print0 2>/dev/null)

while IFS= read -r -d '' plugin_cc; do
  _patch_dart_vlc_soft_texture_present_callback "$plugin_cc"
  _patch_dart_vlc_soft_texture_release_on_unregister "$plugin_cc"
  _patch_dart_vlc_ensure_pixel_buffer_hook "$plugin_cc"
done < <(find "$ROOT/desktop-flutter" -path '*/.plugin_symlinks/dart_vlc/linux/dart_vlc_plugin.cc' -print0 2>/dev/null)

# media_kit_libs_linux: broken mimalloc build (separate `cd` commands do not chain;
# directory-exists check skips building mimalloc.o). Patch pub-cache + plugin symlinks.
_patch_media_kit_mimalloc() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  if ! grep -q 'COMMAND "cd" "out/release"' "$file"; then
    return 0
  fi
  python3 - "$file" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = '''  check_directory_exists_and_not_empty(${MIMALLOC_SRC} MIMALLOC_VALID)

  if(NOT MIMALLOC_VALID)
    message(STATUS "Extracting ${MIMALLOC}...")
    make_directory("${MIMALLOC_SRC}")
    add_custom_command(
      OUTPUT ${MIMALLOC_LIB}
      COMMAND "${CMAKE_COMMAND}" -E tar xzf "${MIMALLOC_ARCHIVE}"

      # add_subdirectory() is too much work. Alternatively building it through command line.
      COMMAND "mkdir" "-p" "out/release"
      COMMAND "cd" "out/release"
      COMMAND "${CMAKE_COMMAND}" "../../mimalloc-2.1.2"
      COMMAND "make"
      WORKING_DIRECTORY "${MIMALLOC_SRC}"
    )
  endif()'''
new = '''  if(NOT EXISTS "${MIMALLOC_LIB}")
    message(STATUS "Building mimalloc static object at ${MIMALLOC_LIB}...")
    make_directory("${MIMALLOC_SRC}")
    add_custom_command(
      OUTPUT ${MIMALLOC_LIB}
      COMMAND "${CMAKE_COMMAND}" -E tar xzf "${MIMALLOC_ARCHIVE}"
      COMMAND "${CMAKE_COMMAND}" -E make_directory "${MIMALLOC_SRC}/out/release"
      COMMAND "${CMAKE_COMMAND}" -S "${MIMALLOC_SRC}/mimalloc-2.1.2" -B "${MIMALLOC_SRC}/out/release"
      COMMAND "${CMAKE_COMMAND}" --build "${MIMALLOC_SRC}/out/release" --target mimalloc-obj-target
      WORKING_DIRECTORY "${MIMALLOC_SRC}"
    )
  endif()'''
if old not in text:
    sys.exit(0)
path.write_text(text.replace(old, new))
print(f"patched media_kit_libs_linux mimalloc build in {path}", file=sys.stderr)
PY
}

while IFS= read -r -d '' cmake_file; do
  _patch_media_kit_mimalloc "$cmake_file"
done < <(find "$_pub_cache/hosted/pub.dev" -path '*/media_kit_libs_linux-*/linux/CMakeLists.txt' -print0 2>/dev/null)

while IFS= read -r -d '' cmake_file; do
  _patch_media_kit_mimalloc "$cmake_file"
done < <(find "$ROOT/desktop-flutter" -path '*/.plugin_symlinks/media_kit_libs_linux/linux/CMakeLists.txt' -print0 2>/dev/null)
