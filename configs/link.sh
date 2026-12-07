#!/usr/bin/env bash
# Link live app configs to this dotfiles repo (idempotent).
# Real files live in ~/dotfiles/configs (and ~/dotfiles/helix_configs for
# Helix); the paths in $HOME become symlinks to them.
#
# Usage:
#   ./configs/link.sh
#   ./configs/link.sh --dry-run
#   ./configs/link.sh --strict      # refuse to replace an existing real dir
#
# On the first run a real config file/dir is moved into the repo. If the repo
# already has a copy, the live path is backed up as <path>.bak.<timestamp> and
# then replaced with a symlink, so nothing is ever silently destroyed.
set -euo pipefail

DOTFILES="${DOTFILES:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CONFIGS="$DOTFILES/configs"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
STATE_ROOT="${XDG_STATE_HOME:-$HOME/.local/state}"
STATE_DIR="$STATE_ROOT/noctalia"
TS="$(date +%Y%m%d-%H%M%S)"
DRY_RUN=0
STRICT=0

say()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
  exit 0
}

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --strict) STRICT=1 ;;
    -h|--help) usage ;;
    *) die "Unknown argument: $arg" ;;
  esac
done

command -v realpath >/dev/null 2>&1 || die "realpath (coreutils) is required."
if [ "$DRY_RUN" -eq 0 ]; then
  mkdir -p "$CONFIGS" "$CONFIG_HOME" "$STATE_DIR"
fi

relpath() { # relpath <target-parent> <source>
  realpath --relative-to="$1" "$2"
}

# link_path <target> <source>
link_path() {
  local target="$1" source="$2" rel current

  if [ -L "$target" ]; then
    current="$(readlink -f "$target" 2>/dev/null || true)"
    if [ "$current" = "$(readlink -f "$source" 2>/dev/null || true)" ]; then
      say "already linked: $target"
      return 0
    fi
    if [ "$DRY_RUN" -eq 1 ]; then
      say "would relink $target -> $source"
      return 0
    fi
    rm -f "$target"
  elif [ -e "$target" ]; then
    # A real file/dir exists. Move it into the repo on the first run, or back
    # it up when the repo already has content.
    if [ -d "$target" ] && [ ! -e "$source" ]; then
      if [ "$DRY_RUN" -eq 1 ]; then
        say "would move $target -> $source"
        return 0
      fi
      mkdir -p "$(dirname "$source")"
      mv "$target" "$source"
      say "moved  $target -> $source"
    elif [ -f "$target" ] && [ ! -e "$source" ]; then
      if [ "$DRY_RUN" -eq 1 ]; then
        say "would move $target -> $source"
        return 0
      fi
      mkdir -p "$(dirname "$source")"
      mv "$target" "$source"
      say "moved  $target -> $source"
    elif [ "$STRICT" -eq 1 ]; then
      die "$target exists and $source already exists (--strict)."
    else
      if [ "$DRY_RUN" -eq 1 ]; then
        say "would back up $target -> $target.bak.$TS and link it"
        return 0
      fi
      mv "$target" "$target.bak.$TS"
      warn "backed up $target -> $target.bak.$TS"
    fi
  fi

  if [ ! -e "$source" ]; then
    die "source does not exist: $source"
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    say "would link $target -> $source"
    return 0
  fi

  mkdir -p "$(dirname "$target")"
  rel="$(relpath "$(dirname "$target")" "$source")"
  ln -sfn "$rel" "$target"
  say "linked $target -> $rel"
}

# Directory configs inside dotfiles/configs.
for name in fish foot hypr mango noctalia; do
  link_path "$CONFIG_HOME/$name" "$CONFIGS/$name"
done

# Helix keeps its config at the repo root (helix_configs/).
link_path "$CONFIG_HOME/helix" "$DOTFILES/helix_configs"

# starship: single file, not a directory.
link_path "$CONFIG_HOME/starship.toml" "$CONFIGS/starship/starship.toml"

# Noctalia GUI-managed files. Noctalia writes through symlinks.
# Kept in noctalia/.state/ so they are not auto-loaded as declarative config.
if [ "$DRY_RUN" -eq 0 ]; then
  mkdir -p "$CONFIGS/noctalia/palettes" "$CONFIGS/noctalia/.state"
fi
for f in settings.toml state.toml; do
  link_path "$STATE_DIR/$f" "$CONFIGS/noctalia/.state/$f"
done

if [ "$DRY_RUN" -eq 1 ]; then
  say "Dry run only: no links were changed."
fi
