#!/usr/bin/env bash
# Link live app configs to this dotfiles repo (idempotent).
# Real files live in ~/dotfiles/configs; $HOME paths become symlinks to them.
set -euo pipefail

DOTFILES="${DOTFILES:-$HOME/dotfiles}"
CONFIGS="$DOTFILES/configs"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/noctalia"

mkdir -p "$CONFIGS" "$CONFIG_HOME" "$STATE_DIR"

# link_dir <name>: move ~/.config/<name> into the repo on first run, then symlink.
link_dir() {
  local name="$1"
  local target="$CONFIG_HOME/$name"
  local source="$CONFIGS/$name"

  if [ -e "$target" ] && [ ! -L "$target" ]; then
    if [ ! -e "$source" ] || [ -z "$(ls -A "$source" 2>/dev/null)" ]; then
      # Remove the empty placeholder first: `mv` would otherwise nest
      # $target inside the existing $source directory.
      rm -rf "$source"
      mv "$target" "$source"
      echo "moved  $target -> $source"
    else
      echo "skip   $target exists and $source is not empty" >&2
      return 1
    fi
  fi

  mkdir -p "$source"

  ln -sfn "../dotfiles/configs/$name" "$target"
  echo "linked $target -> ../dotfiles/configs/$name"
}

link_dir fish
link_dir foot
link_dir hypr
link_dir noctalia
mkdir -p "$CONFIGS/noctalia/palettes" "$CONFIGS/noctalia/.state"

# starship: single file, not a directory
mkdir -p "$CONFIGS/starship"
if [ -e "$CONFIG_HOME/starship.toml" ] && [ ! -L "$CONFIG_HOME/starship.toml" ]; then
  if [ ! -e "$CONFIGS/starship/starship.toml" ]; then
    mv "$CONFIG_HOME/starship.toml" "$CONFIGS/starship/starship.toml"
    echo "moved  $CONFIG_HOME/starship.toml -> $CONFIGS/starship/starship.toml"
  else
    echo "skip   $CONFIG_HOME/starship.toml exists and repo copy is present" >&2
  fi
fi
[ -e "$CONFIGS/starship/starship.toml" ] || : > "$CONFIGS/starship/starship.toml"
ln -sfn "../dotfiles/configs/starship/starship.toml" "$CONFIG_HOME/starship.toml"
echo "linked $CONFIG_HOME/starship.toml -> ../dotfiles/configs/starship/starship.toml"

# Noctalia GUI-managed files. Noctalia writes through symlinks.
# Kept in noctalia/.state/ so they are not auto-loaded as declarative config.
for f in settings.toml state.toml; do
  if [ -e "$STATE_DIR/$f" ] && [ ! -L "$STATE_DIR/$f" ]; then
    if [ ! -e "$CONFIGS/noctalia/.state/$f" ]; then
      mv "$STATE_DIR/$f" "$CONFIGS/noctalia/.state/$f"
      echo "moved  $STATE_DIR/$f -> $CONFIGS/noctalia/.state/$f"
    else
      echo "skip   $STATE_DIR/$f exists and repo copy is present" >&2
    fi
  fi
  if [ -e "$CONFIGS/noctalia/.state/$f" ]; then
    ln -sfn "../../../dotfiles/configs/noctalia/.state/$f" "$STATE_DIR/$f"
    echo "linked $STATE_DIR/$f -> ../../../dotfiles/configs/noctalia/.state/$f"
  fi
done
