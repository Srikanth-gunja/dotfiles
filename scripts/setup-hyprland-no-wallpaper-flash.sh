#!/usr/bin/env bash
# setup-hyprland-no-wallpaper-flash.sh
#
# Stop Hyprland from painting its built-in wall0/1/2.png at login. That image
# is visible for a split second until Noctalia (or another wallpaper client)
# maps the real wallpaper on top of it.
#
# Hyprland draws a background image on every monitor no matter what. The only
# real off-switch is misc:disable_hyprland_logo = true. force_default_wallpaper
# merely selects which stock image is used (-1 = random), it does not disable
# anything.
#
# Options written:
#   misc:disable_hyprland_logo    = true        (the real off-switch)
#   misc:disable_splash_rendering = true        (hide the Hyprland splash text)
#   misc:background_color         = 0xff101010  (shown until the wallpaper loads)
#   misc:force_default_wallpaper  = 0           (irrelevant once the logo is off)
#
# Supported layouts:
#   ~/.config/hypr/hyprland.lua   Hyprland 0.5x Lua config, patched in place
#   ~/.config/hypr/hyprland.conf  classic config, managed misc block appended
#   If a Lua config has no misc block, a small override module is created and
#   loaded from hyprland.lua.
#
# The script is idempotent. Edited files are backed up as
# <file>.bak.<timestamp>. Symlinks are followed, so the backup is a real copy
# and writing through the symlink keeps the dotfiles layout intact.
#
# Run as your normal user after linking your dotfiles:
#   ~/dotfiles/scripts/setup-hyprland-no-wallpaper-flash.sh
#   ~/dotfiles/scripts/setup-hyprland-no-wallpaper-flash.sh --dry-run
#   ~/dotfiles/scripts/setup-hyprland-no-wallpaper-flash.sh --color 0xff1a1a1a
#
# Then log out and back in (or run: hyprctl reload).

set -euo pipefail

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
LUA_CONFIG="$CONFIG_DIR/hyprland.lua"
CONF_CONFIG="$CONFIG_DIR/hyprland.conf"
MODULE="$CONFIG_DIR/no-wallpaper-flash.lua"
TS="$(date +%Y%m%d-%H%M%S)"
DRY_RUN=0
BG_COLOR="0xff101010"
BACKUPS=()

say()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
  exit 0
}

# Config lives in $HOME, so never edit it as root.
if [ "$(id -u)" -eq 0 ]; then
  if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ] && command -v sudo >/dev/null 2>&1; then
    exec sudo -u "$SUDO_USER" -- bash "$0" "$@"
  fi
  die "Run this as your normal user, not root."
fi

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --color)
      [ $# -ge 2 ] || die "--color needs a value (for example 0xff101010)"
      BG_COLOR="$2"
      shift
      ;;
    -h|--help) usage ;;
    *) die "Unknown argument: $1" ;;
  esac
  shift
done

command -v python3 >/dev/null 2>&1 || die "python3 is required."

# Hyprland colours are 0xAARRGGBB. Also accept #RRGGBB / 0xRRGGBB (alpha = ff).
normalize_color() {
  local c="$1"
  if [[ "$c" =~ ^#([0-9a-fA-F]{6})$ ]]; then
    c="0xff${BASH_REMATCH[1]}"
  elif [[ "$c" =~ ^0[xX]([0-9a-fA-F]{6})$ ]]; then
    c="0xff${BASH_REMATCH[1]}"
  fi
  if [[ "$c" =~ ^0[xX]([0-9a-fA-F]{8})$ ]]; then
    printf '0x%s\n' "$(printf '%s' "${BASH_REMATCH[1]}" | tr 'A-F' 'a-f')"
  else
    die "Invalid colour '$1'; expected 0xAARRGGBB (for example 0xff101010) or #RRGGBB"
  fi
}
BG_COLOR="$(normalize_color "$BG_COLOR")"

[ -d "$CONFIG_DIR" ] || die "Hyprland config directory not found: $CONFIG_DIR (start Hyprland once, then re-run)."

HAVE_LUA=0
[ -f "$LUA_CONFIG" ] && HAVE_LUA=1
HAVE_CONF=0
[ -f "$CONF_CONFIG" ] && HAVE_CONF=1
if [ "$HAVE_LUA" -eq 0 ] && [ "$HAVE_CONF" -eq 0 ]; then
  die "Neither hyprland.lua nor hyprland.conf exists in $CONFIG_DIR."
fi
if [ "$HAVE_LUA" -eq 1 ] && [ "$HAVE_CONF" -eq 1 ]; then
  warn "Both hyprland.lua and hyprland.conf exist; patching both (idempotent)."
fi

backup() {
  local f="$1"
  # Keep these on separate lines: in a single `local` statement, $f in the
  # second assignment still refers to the caller's $f.
  local b="$f.bak.$TS"
  local n=1
  if [ "$DRY_RUN" -eq 1 ]; then
    say "would back up $f -> $b"
    return 0
  fi
  [ -e "$f" ] || return 0
  # Two edits within the same second must not overwrite an earlier backup.
  while [ -e "$b" ]; do
    b="$f.bak.$TS.$n"
    n=$((n + 1))
  done
  # -L: follow symlinks, otherwise the "backup" would just be another symlink.
  cp -Lp "$f" "$b"
  say "backed up $f -> $b"
  BACKUPS+=("$b")
}

# ---------------------------------------------------------------- Lua config

lua_ok() {
  local f="$1"
  grep -qE '^[[:space:]]*disable_hyprland_logo[[:space:]]*=[[:space:]]*true' "$f" 2>/dev/null &&
    grep -qE '^[[:space:]]*disable_splash_rendering[[:space:]]*=[[:space:]]*true' "$f" 2>/dev/null &&
    grep -qE '^[[:space:]]*background_color[[:space:]]*=' "$f" 2>/dev/null
}

lua_edit() { # $1 = file, $2 = check|apply
  python3 - "$1" "$BG_COLOR" "$2" <<'PY'
import re
import sys

path, color, mode = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path, "r", encoding="utf-8") as fh:
    text = fh.read()
orig = text

text = re.sub(
    r'(?m)^(\s*)disable_hyprland_logo(\s*)=(\s*)(?:true|false|0|1)\b',
    r'\1disable_hyprland_logo\2= true',
    text,
)
text = re.sub(
    r'(?m)^(\s*)force_default_wallpaper(\s*)=(\s*)(?:-1|[0-9]+)\b',
    r'\1force_default_wallpaper\2= 0',
    text,
)
text = re.sub(
    r'(?m)^(\s*)disable_splash_rendering(\s*)=(\s*)(?:true|false|0|1)\b',
    r'\1disable_splash_rendering\2= true',
    text,
)

need_bg = re.search(r'(?m)^\s*background_color\s*=', text) is None
need_splash = re.search(r'(?m)^\s*disable_splash_rendering\s*=', text) is None

if need_bg or need_splash:
    out = []
    inserted = False
    for line in text.splitlines(keepends=True):
        out.append(line)
        match = re.match(r'^(\s*)disable_hyprland_logo\b', line)
        if match and not inserted:
            indent = match.group(1)
            if need_bg:
                out.append(f'{indent}background_color = {color},\n')
            if need_splash:
                out.append(f'{indent}disable_splash_rendering = true,\n')
            inserted = True
    text = ''.join(out)

changed = text != orig
if mode == 'check':
    sys.exit(0 if changed else 3)
if changed:
    with open(path, 'w', encoding='utf-8') as fh:
        fh.write(text)
PY
}

module_content() {
  cat <<EOF
-- Managed by setup-hyprland-no-wallpaper-flash.sh
-- Loaded from hyprland.lua. Turns off Hyprland's built-in wall0/1/2.png so
-- it cannot flash at login before Noctalia draws the real wallpaper.
hl.config({
  misc = {
    disable_hyprland_logo    = true,
    disable_splash_rendering = true,
    background_color         = $BG_COLOR,
    force_default_wallpaper  = 0,
  },
})
EOF
}

lua_loader_edit() { # $1 = mode (check|apply)
  python3 - "$LUA_CONFIG" "$1" <<'PY'
import re
import sys

path, mode = sys.argv[1], sys.argv[2]
with open(path, "r", encoding="utf-8") as fh:
    text = fh.read()
orig = text

start = "-- >>> wallpaper-flash-fix >>>"
end = "-- <<< wallpaper-flash-fix <<<"
block = f"""{start}
do
  local dir = os.getenv("XDG_CONFIG_HOME")
  if not dir or dir == "" then dir = (os.getenv("HOME") or "") .. "/.config" end
  dofile(dir .. "/hypr/no-wallpaper-flash.lua")
end
{end}
"""

pattern = re.compile(re.escape(start) + r".*?" + re.escape(end) + r"\n?", re.S)
if pattern.search(text):
    text = pattern.sub(block, text, count=1)
else:
    if text and not text.endswith("\n"):
        text += "\n"
    if text.strip():
        text += "\n"
    text += block

changed = text != orig
if mode == 'check':
    sys.exit(0 if changed else 3)
if changed:
    with open(path, 'w', encoding='utf-8') as fh:
        fh.write(text)
PY
}

ensure_lua_override() {
  [ -f "$LUA_CONFIG" ] || die "No $LUA_CONFIG to load the override module from."

  if [ -f "$MODULE" ] && [ "$(cat "$MODULE")" = "$(module_content)" ]; then
    say "already configured: $MODULE"
  elif [ "$DRY_RUN" -eq 1 ]; then
    say "would create/update $MODULE"
  else
    if [ -f "$MODULE" ]; then
      backup "$MODULE"
    fi
    module_content >"$MODULE"
    say "wrote $MODULE"
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    say "would load the override from $LUA_CONFIG"
    return 0
  fi

  local rc=0
  lua_loader_edit check || rc=$?
  if [ "$rc" -eq 3 ]; then
    say "override already loaded by $LUA_CONFIG"
    return 0
  fi
  [ "$rc" -eq 0 ] || die "failed to inspect $LUA_CONFIG"

  backup "$LUA_CONFIG"
  lua_loader_edit apply
  say "added override loader to $LUA_CONFIG"
}

lua_patch() {
  local f="$1"
  if lua_ok "$f"; then
    say "already configured: $f"
    return 0
  fi
  if [ "$DRY_RUN" -eq 1 ]; then
    say "would patch $f"
    return 0
  fi

  backup "$f"
  lua_edit "$f" apply
  if lua_ok "$f"; then
    say "patched $f"
  else
    warn "could not set every option in $f; using the override module instead."
    ensure_lua_override
  fi
}

# ---------------------------------------------------------------- classic conf

conf_edit() { # $1 = file, $2 = check|apply
  python3 - "$1" "$BG_COLOR" "$2" <<'PY'
import re
import sys

path, color, mode = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path, "r", encoding="utf-8") as fh:
    text = fh.read()
orig = text

start = "# >>> wallpaper-flash-fix >>>"
end = "# <<< wallpaper-flash-fix <<<"
block = f"""{start}
misc {{
    disable_hyprland_logo    = true
    disable_splash_rendering = true
    background_color         = {color}
    force_default_wallpaper  = 0
}}
{end}
"""

pattern = re.compile(re.escape(start) + r".*?" + re.escape(end) + r"\n?", re.S)
if pattern.search(text):
    text = pattern.sub(block, text, count=1)
else:
    if text and not text.endswith("\n"):
        text += "\n"
    text += ("\n" if text.strip() else "") + block

changed = text != orig
if mode == 'check':
    sys.exit(0 if changed else 3)
if changed:
    with open(path, 'w', encoding='utf-8') as fh:
        fh.write(text)
PY
}

conf_patch() {
  local f="$1" rc=0
  if [ "$DRY_RUN" -eq 1 ]; then
    say "would ensure the managed misc block in $f"
    return 0
  fi

  conf_edit "$f" check || rc=$?
  if [ "$rc" -eq 3 ]; then
    say "already configured: $f"
    return 0
  fi
  [ "$rc" -eq 0 ] || die "failed to inspect $f"

  backup "$f"
  conf_edit "$f" apply
  say "patched $f"
}

# ---------------------------------------------------------------- apply

say "Hyprland config: $CONFIG_DIR"
say "Background colour: $BG_COLOR"

if [ "$HAVE_LUA" -eq 1 ]; then
  LUA_FILES=()
  for f in "$CONFIG_DIR"/*.lua; do
    [ -e "$f" ] || continue
    # The override module is handled by ensure_lua_override(), never as a
    # user config to patch.
    if [ "$f" = "$MODULE" ]; then
      continue
    fi
    if grep -qE '^[[:space:]]*disable_hyprland_logo[[:space:]]*=' "$f" 2>/dev/null; then
      LUA_FILES+=("$f")
    fi
  done

  if [ "${#LUA_FILES[@]}" -gt 0 ]; then
    for f in "${LUA_FILES[@]}"; do
      lua_patch "$f"
    done
  else
    ensure_lua_override
  fi
fi

if [ "$HAVE_CONF" -eq 1 ]; then
  conf_patch "$CONF_CONFIG"
fi

# ---------------------------------------------------------------- verify

if [ "$DRY_RUN" -eq 0 ] && command -v hyprctl >/dev/null 2>&1 && [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
  if hyprctl reload >/dev/null 2>&1; then
    sleep 0.3
    say "Hyprland reloaded; active values:"
    printf '    misc:disable_hyprland_logo    = %s\n' "$(hyprctl getoption misc:disable_hyprland_logo 2>/dev/null | sed -n 's/^bool: //p')"
    printf '    misc:disable_splash_rendering = %s\n' "$(hyprctl getoption misc:disable_splash_rendering 2>/dev/null | sed -n 's/^bool: //p')"
    printf '    misc:background_color         = %s\n' "$(hyprctl getoption misc:background_color 2>/dev/null | sed -n 's/^int: //p')"
  else
    warn "hyprctl reload failed; log out and back in to apply."
  fi
else
  say "Not applying to a running session; log out and back in to see the change."
fi

printf '\n'
if [ "${#BACKUPS[@]}" -gt 0 ]; then
  printf 'Backups:\n'
  printf '  %s\n' "${BACKUPS[@]}"
  printf '\n'
fi

cat <<'EOF'
Hyprland's stock wallpapers are now disabled. The screen will show the
configured background colour for the brief moment before Noctalia's wallpaper
appears, instead of a stock Hyprland wallpaper. A pre-resized wallpaper
decodes faster, which shortens that moment further.

This script is idempotent; run it again any time.
EOF
