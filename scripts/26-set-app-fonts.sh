#!/usr/bin/env bash
# 26-set-app-fonts.sh
#
# Put Iosevka Nerd Font 12 pt everywhere: GTK 3/4, GNOME/GSettings, xsettingsd,
# Qt 5/6 (qt5ct + qt6ct), foot and kitty. Also applies the dark GTK/icon theme.
#
# Noctalia regenerates the Qt/GTK colour templates when the wallpaper palette
# changes; this script only touches the font/size/theme keys, so it is safe to
# re-run after a theme change:
#
#   ~/dotfiles/scripts/26-set-app-fonts.sh
#   ~/dotfiles/scripts/26-set-app-fonts.sh --dry-run
#
# Files are backed up under
#   ~/.local/state/dotfiles-install/backups/
# unless they live inside this dotfiles repo, in which case the git history is
# the backup.

set -euo pipefail

DOTFILES="${DOTFILES:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
BACKUP_DIR="$STATE_HOME/dotfiles-install/backups"
TS="$(date +%Y%m%d-%H%M%S)"

FONT_FAMILY="Iosevka Nerd Font"
MONO_FAMILY="Iosevka Nerd Font Mono"
FONT_SIZE=12
GTK_THEME="adw-gtk3-dark"
ICON_THEME="Papirus-Dark"

DRY_RUN=0
say()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
info() { printf '\033[1;34m::\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
  exit 0
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage ;;
    *) die "Unknown argument: $1" ;;
  esac
  shift
done

mkdir -p "$BACKUP_DIR"

backup() {
  local file="$1"
  [ -e "$file" ] || return 0
  [ "$DRY_RUN" -eq 1 ] && { say "would back up $file"; return 0; }
  cp -a "$file" "$BACKUP_DIR/$(basename "$file").bak.$TS"
}

gs_set() {
  local schema="$1" key="$2" value="$3"
  if ! gsettings list-schemas 2>/dev/null | grep -qx "$schema"; then
    warn "GSettings schema missing: $schema ($key)"
    return 0
  fi
  if [ "$DRY_RUN" -eq 1 ]; then
    say "would set $schema $key = $value"
    return 0
  fi
  gsettings set "$schema" "$key" "$value"
  info "$schema $key = $value"
}

# Python helper: set INI-style keys in a section, preserving other content.
ini_set() { # ini_set <file> <section> <key=value>...
  local file="$1" section="$2"
  shift 2
  [ "$DRY_RUN" -eq 1 ] && { say "would update $file"; return 0; }
  backup "$file"
  mkdir -p "$(dirname "$file")"
  python3 - "$file" "$section" "$@" <<'PY'
import sys

path, section = sys.argv[1], sys.argv[2]
pairs = []
for item in sys.argv[3:]:
    key, _, value = item.partition("=")
    pairs.append((key.strip(), value.strip()))

try:
    with open(path, "r", encoding="utf-8") as fh:
        lines = fh.read().splitlines()
except FileNotFoundError:
    lines = []

section_header = f"[{section}]"
section_index = None
for i, line in enumerate(lines):
    if line.strip() == section_header:
        section_index = i
        break

if section_index is None:
    if lines and lines[-1].strip():
        lines.append("")
    lines.append(section_header)
    section_index = len(lines) - 1

# Find the end of the section.
end = len(lines)
for i in range(section_index + 1, len(lines)):
    if lines[i].lstrip().startswith("["):
        end = i
        break

wanted = dict(pairs)
seen = set()
for i in range(section_index + 1, end):
    line = lines[i]
    stripped = line.lstrip()
    if "=" in stripped and not stripped.startswith(("#", ";")):
        key = stripped.split("=", 1)[0].strip()
        if key in wanted:
            indent = line[: len(line) - len(stripped)]
            lines[i] = f"{indent}{key}={wanted[key]}"
            seen.add(key)

missing = [(k, v) for k, v in pairs if k not in seen]
if missing:
    insert_at = end
    for k, v in missing:
        lines.insert(insert_at, f"{k}={v}")
        insert_at += 1

with open(path, "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines) + "\n")
PY
  info "updated $file"
}

# ---------------------------------------------------------------- GSettings
gs_set org.gnome.desktop.interface font-name "$FONT_FAMILY $FONT_SIZE"
gs_set org.gnome.desktop.interface document-font-name "$FONT_FAMILY $FONT_SIZE"
gs_set org.gnome.desktop.interface monospace-font-name "$MONO_FAMILY $FONT_SIZE"
gs_set org.gnome.desktop.interface gtk-theme "$GTK_THEME"
gs_set org.gnome.desktop.interface icon-theme "$ICON_THEME"
gs_set org.gnome.desktop.interface color-scheme "prefer-dark"
gs_set org.gnome.desktop.interface cursor-theme "default"
gs_set org.gnome.desktop.interface cursor-size 24
gs_set org.gnome.desktop.interface font-antialiasing "grayscale"
gs_set org.gnome.desktop.interface font-hinting "slight"
gs_set org.gnome.desktop.interface font-rgba-order "rgb"

# ---------------------------------------------------------------- GTK 3 / 4
for version in 3.0 4.0; do
  ini_set "$CONFIG_HOME/gtk-$version/settings.ini" Settings \
    "gtk-font-name=$FONT_FAMILY $FONT_SIZE" \
    "gtk-theme-name=$GTK_THEME" \
    "gtk-icon-theme-name=$ICON_THEME" \
    "gtk-cursor-theme-name=default" \
    "gtk-cursor-theme-size=24" \
    "gtk-application-prefer-dark-theme=1"
done

# ---------------------------------------------------------------- xsettingsd
XSET="$CONFIG_HOME/xsettingsd/xsettingsd.conf"
if [ "$DRY_RUN" -eq 1 ]; then
  say "would update $XSET"
else
  backup "$XSET"
  mkdir -p "$(dirname "$XSET")"
  python3 - "$XSET" "$FONT_FAMILY $FONT_SIZE" "$MONO_FAMILY $FONT_SIZE" \
    "$GTK_THEME" "$ICON_THEME" <<'PY'
import sys

path, font, mono, theme, icons = sys.argv[1:6]
try:
    lines = open(path, encoding="utf-8").read().splitlines()
except FileNotFoundError:
    lines = []

want = {
    "Gtk/FontName": f'"{font}"',
    "Gtk/MonospaceFontName": f'"{mono}"',
    "Net/ThemeName": f'"{theme}"',
    "Net/IconThemeName": f'"{icons}"',
}
seen = set()
out = []
for line in lines:
    key = line.split(None, 1)[0] if line.strip() else ""
    if key in want:
        out.append(f"{key} {want[key]}")
        seen.add(key)
    else:
        out.append(line)
for key, value in want.items():
    if key not in seen:
        out.append(f"{key} {value}")
with open(path, "w", encoding="utf-8") as fh:
    fh.write("\n".join(out) + "\n")
PY
  info "updated $XSET"
fi

# ---------------------------------------------------------------- Qt 5 / 6
qt_patch() { # qt_patch <file> <style-extra>
  local file="$1"
  [ -f "$file" ] || { warn "Qt config not found yet: $file (Noctalia creates it at login)"; return 0; }
  if [ "$DRY_RUN" -eq 1 ]; then
    say "would set $FONT_FAMILY ${FONT_SIZE}pt in $file"
    return 0
  fi
  backup "$file"
  python3 - "$file" "$FONT_SIZE" <<'PY'
import re
import sys

path, size = sys.argv[1], sys.argv[2]
text = open(path, encoding="utf-8").read()
orig = text
text = re.sub(
    r'(?m)^(\s*(?:fixed|general)\s*=\s*"Iosevka Nerd Font,)\d+',
    rf'\g<1>{size}',
    text,
)
if text != orig:
    open(path, "w", encoding="utf-8").write(text)
PY
  info "updated $file"
}

qt_patch "$CONFIG_HOME/qt6ct/qt6ct.conf"
qt_patch "$CONFIG_HOME/qt5ct/qt5ct.conf"

# ---------------------------------------------------------------- foot
FOOT="$CONFIG_HOME/foot/foot.ini"
if [ -f "$FOOT" ]; then
  if [ "$DRY_RUN" -eq 1 ]; then
    say "would set foot font to $MONO_FAMILY:size=$FONT_SIZE"
  else
    backup "$FOOT"
    python3 - "$FOOT" "$MONO_FAMILY" "$FONT_SIZE" <<'PY'
import re
import sys

path, family, size = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(path, encoding="utf-8").read()
line = f"font={family}:size={size}"
if re.search(r"(?m)^\s*font\s*=", text):
    text = re.sub(r"(?m)^\s*font\s*=.*$", line, text, count=1)
else:
    text = text.replace("[main]\n", f"[main]\n{line}\n", 1)
open(path, "w", encoding="utf-8").write(text)
PY
    info "updated $FOOT"
  fi
else
  info "foot config not linked yet: $FOOT"
fi

# ---------------------------------------------------------------- kitty (optional)
KITTY="$CONFIG_HOME/kitty/kitty.conf"
if [ -f "$KITTY" ]; then
  if [ "$DRY_RUN" -eq 1 ]; then
    say "would set kitty font to $FONT_FAMILY ${FONT_SIZE}.0"
  else
    backup "$KITTY"
    python3 - "$KITTY" "$FONT_FAMILY" "$FONT_SIZE" <<'PY'
import re
import sys

path, family, size = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(path, encoding="utf-8").read()
for key, value in (("font_family", family), ("font_size", f"{size}.0")):
    if re.search(rf"(?m)^\s*{key}\s+", text):
        text = re.sub(rf"(?m)^\s*{key}\s+.*$", f"{key} {value}", text, count=1)
    else:
        text += f"\n{key} {value}\n"
open(path, "w", encoding="utf-8").write(text)
PY
    info "updated $KITTY"
  fi
fi

if [ "$DRY_RUN" -eq 1 ]; then
  say "Dry run only: nothing was written."
  exit 0
fi

fc-cache -f >/dev/null 2>&1 || true
say "Applied $FONT_FAMILY ${FONT_SIZE}pt everywhere."
say "Qt apps need a new login (or restart) to pick up qt5ct/qt6ct changes."
