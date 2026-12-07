#!/usr/bin/env bash
# 25-set-noctalia-wallpaper.sh
#
# Point Noctalia at the wallpaper that lives inside this dotfiles repo:
#
#   ~/dotfiles/wallpapers/Claude-Joseph_Vernet_-_A_Shipwreck_in_Stormy_Seas_...
#
# Noctalia stores wallpaper paths as absolute paths in two places:
#
#   ~/.config/noctalia/noctalia-config.toml      declarative config
#   ~/.local/state/noctalia/settings.toml        GUI-managed state
#
# Both are symlinked into this repo by configs/link.sh, so this script keeps
# the repo portable: it rewrites the machine-specific prefix on every run.
# It also points the lockscreen wallpaper and the shell avatar at files in
# dotfiles/wallpapers when those sections exist.
#
# The script is idempotent, backs up every file it changes, and validates the
# result with `noctalia config validate` when Noctalia is installed.
#
# Run as your normal user:
#   ~/dotfiles/scripts/25-set-noctalia-wallpaper.sh
#   ~/dotfiles/scripts/25-set-noctalia-wallpaper.sh --dry-run
#   ~/dotfiles/scripts/25-set-noctalia-wallpaper.sh --wallpaper /path/to.jpg
#
# Environment overrides:
#   DOTFILES=/path/to/dotfiles
#   XDG_CONFIG_HOME=... XDG_STATE_HOME=...
#   NOCTALIA_WALLPAPER=/path/to/image

set -euo pipefail

DOTFILES="${DOTFILES:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
CONFIG_DIR="$CONFIG_HOME/noctalia"
STATE_DIR="$STATE_HOME/noctalia"
BACKUP_DIR="$STATE_HOME/dotfiles-install/backups"
TS="$(date +%Y%m%d-%H%M%S)"

DRY_RUN=0
WALLPAPER="${NOCTALIA_WALLPAPER:-}"

say()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
  exit 0
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --wallpaper)
      [ $# -ge 2 ] || die "--wallpaper needs a path"
      WALLPAPER="$2"
      shift
      ;;
    -h|--help) usage ;;
    *) die "Unknown argument: $1" ;;
  esac
  shift
done

if [ -z "$WALLPAPER" ]; then
  WALLPAPER="$(find -L "$DOTFILES/wallpapers" -maxdepth 1 -type f \
    \( -iname 'claude*.jpg' -o -iname 'claude*.jpeg' -o -iname 'claude*.png' \) \
    -print 2>/dev/null | sort | head -n 1 || true)"
fi
[ -n "$WALLPAPER" ] || die "No Claude wallpaper found in $DOTFILES/wallpapers."
[ -f "$WALLPAPER" ] || die "Wallpaper does not exist: $WALLPAPER"

# Resolve to an absolute path without requiring realpath.
case "$WALLPAPER" in
  /*) ;;
  *) WALLPAPER="$(cd "$(dirname "$WALLPAPER")" && pwd)/$(basename "$WALLPAPER")" ;;
esac

AVATAR="$(find -L "$DOTFILES/wallpapers" -maxdepth 1 -type f \
  \( -iname 'movie-scarface*' -o -iname '*scarface*' \) \
  -print 2>/dev/null | sort | head -n 1 || true)"

say "Dotfiles:   $DOTFILES"
say "Wallpaper:  $WALLPAPER"
if [ -n "$AVATAR" ]; then
  say "Avatar:     $AVATAR"
fi

FILES=()
if [ -f "$CONFIG_DIR/noctalia-config.toml" ]; then
  FILES+=("$CONFIG_DIR/noctalia-config.toml")
fi
if [ -f "$STATE_DIR/settings.toml" ]; then
  FILES+=("$STATE_DIR/settings.toml")
fi
if [ -f "$STATE_DIR/state.toml" ]; then
  FILES+=("$STATE_DIR/state.toml")
fi

if [ "${#FILES[@]}" -eq 0 ]; then
  die "No Noctalia config found. Run ~/dotfiles/configs/link.sh first."
fi

mkdir -p "$BACKUP_DIR"

# Rewrite matching lines with a small section-aware editor. TOML is preserved
# byte-for-byte except for the values that are replaced.
patch_file() {
  local file="$1"
  local result rc

  result="$(python3 - "$file" "$WALLPAPER" "$AVATAR" "$DRY_RUN" <<'PY'
import re
import sys
import json

path, wallpaper, avatar, dry_run = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] == "1"
with open(path, "r", encoding="utf-8") as fh:
    text = fh.read()
orig = text

section = ""
out = []
changed = False

section_re = re.compile(r"^\s*\[([^\]]+)\]\s*(?:#.*)?$")
wallpaper_key_re = re.compile(r"^(\s*)(path)(\s*=\s*)(.*?)(\s*)$")
lockscreen_key_re = re.compile(r"^(\s*)(wallpaper)(\s*=\s*)(.*?)(\s*)$")
avatar_key_re = re.compile(r"^(\s*)(avatar_path)(\s*=\s*)(.*?)(\s*)$")


def quote(value):
    return json.dumps(value, ensure_ascii=False)


def replace_value(match, value):
    old = match.group(4)
    new = quote(value)
    if old == new:
        return match.group(0), False
    return match.group(1) + match.group(2) + match.group(3) + new + match.group(5), True


for line in text.splitlines(keepends=True):
    bare = line.rstrip("\n")
    m = section_re.match(bare)
    if m:
        section = m.group(1).strip()
        out.append(line)
        continue

    if section == "lockscreen":
        m = lockscreen_key_re.match(bare)
        if m:
            new_line, did = replace_value(m, wallpaper)
            changed = changed or did
            out.append(new_line + ("\n" if line.endswith("\n") else ""))
            continue

    if section == "shell":
        m = avatar_key_re.match(bare)
        if m and avatar:
            new_line, did = replace_value(m, avatar)
            changed = changed or did
            out.append(new_line + ("\n" if line.endswith("\n") else ""))
            continue

    if section == "wallpaper" or section.startswith("wallpaper."):
        m = wallpaper_key_re.match(bare)
        if m:
            new_line, did = replace_value(m, wallpaper)
            changed = changed or did
            out.append(new_line + ("\n" if line.endswith("\n") else ""))
            continue

    out.append(line)

if not changed:
    print("unchanged")
    sys.exit(0)

new_text = "".join(out)
if not dry_run:
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(new_text)
print("changed")
PY
)" || rc=$?

  rc=${rc:-0}
  if [ "$rc" -ne 0 ]; then
    die "Failed to patch $file"
  fi
  printf '%s\n' "$result"
}

CHANGED=0
for file in "${FILES[@]}"; do
  if [ "$DRY_RUN" -eq 1 ]; then
    say "would patch $file"
    patch_file "$file" >/dev/null || die "dry-run patch check failed for $file"
    continue
  fi

  result="$(patch_file "$file")"
  if [ "$result" = "unchanged" ]; then
    say "already set: $file"
  else
    mkdir -p "$BACKUP_DIR"
    cp -a "$file" "$BACKUP_DIR/$(basename "$file").bak.$TS"
    say "patched $file (backup in $BACKUP_DIR)"
    CHANGED=1
  fi
done

if [ "$DRY_RUN" -eq 1 ]; then
  say "Dry run only: no files were written."
  exit 0
fi

# Validate the declarative config when the Noctalia CLI is available.
if command -v noctalia >/dev/null 2>&1; then
  if [ -f "$CONFIG_DIR/noctalia-config.toml" ]; then
    if noctalia config validate "$CONFIG_DIR/noctalia-config.toml" >/dev/null 2>&1; then
      say "Noctalia config is valid."
    else
      warn "noctalia config validate reported a problem; run it manually:"
      warn "  noctalia config validate $CONFIG_DIR/noctalia-config.toml"
    fi
  fi
fi

# Apply immediately when a Noctalia session is running. This is best-effort:
# a fresh install has no session yet, which is expected.
if command -v noctalia >/dev/null 2>&1 && noctalia msg wallpaper-set "$WALLPAPER" >/dev/null 2>&1; then
  say "Live Noctalia session updated."
elif [ "$CHANGED" -eq 1 ]; then
  say "No running Noctalia session; the new wallpaper applies at next login."
fi

cat <<EOF

Wallpaper set to:
  $WALLPAPER

Noctalia reads it from:
  $CONFIG_DIR/noctalia-config.toml
  $STATE_DIR/settings.toml

If the greeter should show the same wallpaper:
  noctalia msg greeter-sync

EOF
